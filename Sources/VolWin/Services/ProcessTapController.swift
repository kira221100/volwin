import CoreAudio
import Foundation
import os
import VolWinCore

/// Real-time safe gain & peak meter state shared between the main thread and CoreAudio IOProc.
/// Uses `os_unfair_lock` with zero allocations so it is safe inside the HAL IO thread.
final class TapAudioState: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var _targetGain: Float = 1.0
    private var _currentGain: Float = 1.0
    private var _peakLevel: Float = 0.0
    private var _meterEnabled: Bool = false

    func setTargetGain(_ gain: Float) {
        os_unfair_lock_lock(&lock)
        _targetGain = gain
        os_unfair_lock_unlock(&lock)
    }

    func setMeterEnabled(_ enabled: Bool) {
        os_unfair_lock_lock(&lock)
        _meterEnabled = enabled
        if !enabled {
            _peakLevel = 0.0
        }
        os_unfair_lock_unlock(&lock)
    }

    func consumeSnapshot() -> (current: Float, target: Float, meterEnabled: Bool) {
        os_unfair_lock_lock(&lock)
        let snap = (_currentGain, _targetGain, _meterEnabled)
        os_unfair_lock_unlock(&lock)
        return snap
    }

    func storeCurrentGainAndPeak(current: Float, peak: Float, updatePeak: Bool) {
        os_unfair_lock_lock(&lock)
        _currentGain = current
        if updatePeak {
            _peakLevel = max(peak, _peakLevel * 0.82)
        }
        os_unfair_lock_unlock(&lock)
    }

    func readAndDecayPeak() -> Float {
        os_unfair_lock_lock(&lock)
        let value = _peakLevel
        _peakLevel *= 0.85
        if _peakLevel < 0.002 {
            _peakLevel = 0.0
        }
        os_unfair_lock_unlock(&lock)
        return value
    }
}

public enum ProcessTapError: Error {
    case permissionDenied(OSStatus)
    case tapCreationFailed(OSStatus)
    case aggregateCreationFailed(OSStatus)
    case ioProcFailed(OSStatus)
    case startFailed(OSStatus)
    case missingOutputDevice
}

@available(macOS 14.2, *)
public final class ProcessTapController {
    public let groupID: String
    public let processObjectIDs: [AudioObjectID]
    public let outputDeviceUID: String

    private let state = TapAudioState()
    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?

    public init(
        groupID: String,
        processObjectIDs: [AudioObjectID],
        outputDeviceUID: String,
        initialGain: Float,
        meterEnabled: Bool = false
    ) {
        self.groupID = groupID
        self.processObjectIDs = processObjectIDs
        self.outputDeviceUID = outputDeviceUID
        state.setTargetGain(initialGain)
        state.setMeterEnabled(meterEnabled)
    }

    deinit {
        stop()
    }

    public func updateGain(_ gain: Float) {
        state.setTargetGain(gain)
    }

    public func setMeterEnabled(_ enabled: Bool) {
        state.setMeterEnabled(enabled)
    }

    public var peakLevel: Float {
        state.readAndDecayPeak()
    }

    public func start() throws {
        stop()

        let tapDescription = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        let tapUUID = UUID()
        tapDescription.uuid = tapUUID
        tapDescription.name = "VolWin Tap (\(groupID))"
        tapDescription.muteBehavior = .mutedWhenTapped
        tapDescription.isPrivate = true

        var createdTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(tapDescription, &createdTapID)
        if tapStatus != noErr {
            if tapStatus == kAudioHardwareIllegalOperationError || tapStatus == -66753 || tapStatus == 1852797029 {
                throw ProcessTapError.permissionDenied(tapStatus)
            }
            throw ProcessTapError.tapCreationFailed(tapStatus)
        }
        tapID = createdTapID

        let aggregateUID = "io.github.kira221100.VolWin.\(UUID().uuidString)"
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "VolWin Tap Device",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceMainSubDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [
                    kAudioSubDeviceUIDKey: outputDeviceUID
                ]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: tapUUID.uuidString
                ]
            ]
        ]

        var createdAggID = AudioDeviceID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &createdAggID)
        if aggStatus != noErr {
            stop()
            throw ProcessTapError.aggregateCreationFailed(aggStatus)
        }
        aggregateDeviceID = createdAggID

        let sharedState = state
        var createdIOProcID: AudioDeviceIOProcID?
        // Pass `nil` dispatch queue so CoreAudio invokes the block directly on the HAL IO thread
        // with zero extra threads, dispatch hops, or wakeups.
        let ioStatus = AudioDeviceCreateIOProcIDWithBlock(
            &createdIOProcID,
            aggregateDeviceID,
            nil
        ) { _, inInputData, _, outOutputData, _ in
            let snap = sharedState.consumeSnapshot()
            var currentGain = snap.current
            let targetGain = snap.target
            let meterEnabled = snap.meterEnabled

            let inputBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
            let outputBuffers = UnsafeMutableAudioBufferListPointer(outOutputData)
            let bufferCount = min(inputBuffers.count, outputBuffers.count)

            // Fast path 1: completely muted — zero per-sample math.
            if targetGain <= 0.0001 && currentGain <= 0.0001 {
                for b in 0..<outputBuffers.count {
                    if let outRaw = outputBuffers[b].mData {
                        memset(outRaw, 0, Int(outputBuffers[b].mDataByteSize))
                    }
                }
                if meterEnabled || currentGain != 0.0 {
                    sharedState.storeCurrentGainAndPeak(current: 0.0, peak: 0.0, updatePeak: meterEnabled)
                }
                return
            }

            var blockPeak: Float = 0.0
            let isSteady = abs(targetGain - currentGain) < 0.0001

            // Fast path 2: steady attenuation/unity (<= 1.0) — tight SIMD-friendly loop, no softClip.
            if isSteady && targetGain <= 1.0 {
                let gain = targetGain
                for b in 0..<bufferCount {
                    guard let inRaw = inputBuffers[b].mData,
                          let outRaw = outputBuffers[b].mData else {
                        continue
                    }
                    let inCount = Int(inputBuffers[b].mDataByteSize) / MemoryLayout<Float>.size
                    let outCount = Int(outputBuffers[b].mDataByteSize) / MemoryLayout<Float>.size
                    let sampleCount = min(inCount, outCount)
                    let inPtr = inRaw.assumingMemoryBound(to: Float.self)
                    let outPtr = outRaw.assumingMemoryBound(to: Float.self)

                    if meterEnabled {
                        for i in 0..<sampleCount {
                            let s = inPtr[i] * gain
                            outPtr[i] = s
                            let mag = abs(s)
                            if mag > blockPeak { blockPeak = mag }
                        }
                    } else {
                        for i in 0..<sampleCount {
                            outPtr[i] = inPtr[i] * gain
                        }
                    }

                    if outCount > sampleCount {
                        memset(outPtr.advanced(by: sampleCount), 0, (outCount - sampleCount) * MemoryLayout<Float>.size)
                    }
                }

                if outputBuffers.count > bufferCount {
                    for b in bufferCount..<outputBuffers.count {
                        if let outRaw = outputBuffers[b].mData {
                            memset(outRaw, 0, Int(outputBuffers[b].mDataByteSize))
                        }
                    }
                }

                if meterEnabled {
                    sharedState.storeCurrentGainAndPeak(current: gain, peak: min(1.0, blockPeak), updatePeak: true)
                }
                return
            }

            // General path: ramping or boost (> 1.0 with softClip).
            for b in 0..<bufferCount {
                guard let inRaw = inputBuffers[b].mData,
                      let outRaw = outputBuffers[b].mData else {
                    continue
                }
                let inCount = Int(inputBuffers[b].mDataByteSize) / MemoryLayout<Float>.size
                let outCount = Int(outputBuffers[b].mDataByteSize) / MemoryLayout<Float>.size
                let sampleCount = min(inCount, outCount)
                let inPtr = inRaw.assumingMemoryBound(to: Float.self)
                let outPtr = outRaw.assumingMemoryBound(to: Float.self)

                var bufferGain = currentGain
                if sampleCount > 0 {
                    let step = isSteady ? 0.0 : (targetGain - bufferGain) / Float(sampleCount)
                    for i in 0..<sampleCount {
                        bufferGain += step
                        let scaled = inPtr[i] * bufferGain
                        let outputSample = bufferGain > 1.0 ? VolumeCurve.softClip(scaled) : scaled
                        outPtr[i] = outputSample
                        if meterEnabled {
                            let mag = abs(outputSample)
                            if mag > blockPeak { blockPeak = mag }
                        }
                    }
                    if b == bufferCount - 1 {
                        currentGain = abs(targetGain - bufferGain) < 0.0005 ? targetGain : bufferGain
                    }
                }
                if outCount > sampleCount {
                    memset(outPtr.advanced(by: sampleCount), 0, (outCount - sampleCount) * MemoryLayout<Float>.size)
                }
            }

            if outputBuffers.count > bufferCount {
                for b in bufferCount..<outputBuffers.count {
                    if let outRaw = outputBuffers[b].mData {
                        memset(outRaw, 0, Int(outputBuffers[b].mDataByteSize))
                    }
                }
            }

            sharedState.storeCurrentGainAndPeak(current: currentGain, peak: min(1.0, blockPeak), updatePeak: meterEnabled)
        }

        if ioStatus != noErr || createdIOProcID == nil {
            stop()
            throw ProcessTapError.ioProcFailed(ioStatus)
        }
        ioProcID = createdIOProcID

        let startStatus = AudioDeviceStart(aggregateDeviceID, createdIOProcID)
        if startStatus != noErr {
            stop()
            throw ProcessTapError.startFailed(startStatus)
        }
    }

    public func stop() {
        if let ioProcID, aggregateDeviceID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateDeviceID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, ioProcID)
            self.ioProcID = nil
        }
        if aggregateDeviceID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
    }
}
