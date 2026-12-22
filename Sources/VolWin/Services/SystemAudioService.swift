import AudioToolbox
import CoreAudio
import Foundation
import os
import VolWinCore

/// Lock-protected coalescing buffer so rapid slider drags collapse into the latest
/// CoreAudio IPC write without blocking `@MainActor` or building a queue backlog.
private final class VolumeWriteCoalescer: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var pending: (deviceID: AudioDeviceID, volume: Float)?
    private var isFlushing = false

    func enqueue(deviceID: AudioDeviceID, volume: Float, on queue: DispatchQueue, write: @escaping @Sendable (AudioDeviceID, Float) -> Void) {
        let shouldSchedule: Bool
        os_unfair_lock_lock(&lock)
        pending = (deviceID, volume)
        if !isFlushing {
            isFlushing = true
            shouldSchedule = true
        } else {
            shouldSchedule = false
        }
        os_unfair_lock_unlock(&lock)

        guard shouldSchedule else { return }
        queue.async { [weak self] in
            self?.drain(write: write)
        }
    }

    private func drain(write: (AudioDeviceID, Float) -> Void) {
        while true {
            os_unfair_lock_lock(&lock)
            guard let next = pending else {
                isFlushing = false
                os_unfair_lock_unlock(&lock)
                return
            }
            pending = nil
            os_unfair_lock_unlock(&lock)
            write(next.deviceID, next.volume)
        }
    }
}

@MainActor
public final class SystemAudioService: ObservableObject {
    @Published public private(set) var outputDevices: [AudioOutputDevice] = []
    @Published public private(set) var defaultOutputDeviceID: AudioDeviceID = kAudioObjectUnknown
    @Published public private(set) var defaultOutputDeviceUID: String?
    @Published public var masterVolume: Float = 1.0
    @Published public var isMasterMuted: Bool = false
    @Published public private(set) var isDimmed: Bool = false

    public var onDefaultDeviceChanged: ((AudioDeviceID, String?) -> Void)?

    private let hardwareQueue = DispatchQueue(label: "io.github.kira221100.VolWin.systemAudio", qos: .userInteractive)
    private let volumeCoalescer = VolumeWriteCoalescer()
    private var lastLocalVolumeWriteAt: CFAbsoluteTime = 0
    private var lastLocalMuteWriteAt: CFAbsoluteTime = 0
    private var preDimVolume: Float?

    private var observedDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var systemListenerBlock: AudioObjectPropertyListenerBlock?
    private var deviceListenerBlock: AudioObjectPropertyListenerBlock?

    public init() {
        refreshAll()
        installSystemListeners()
    }

    deinit {
        let systemID = AudioObjectID(kAudioObjectSystemObject)
        if let block = systemListenerBlock {
            var defaultAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var devicesAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(systemID, &defaultAddr, DispatchQueue.main, block)
            AudioObjectRemovePropertyListenerBlock(systemID, &devicesAddr, DispatchQueue.main, block)
        }
        if observedDeviceID != kAudioObjectUnknown, let block = deviceListenerBlock {
            var volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(observedDeviceID, &volAddr, DispatchQueue.main, block)
            AudioObjectRemovePropertyListenerBlock(observedDeviceID, &muteAddr, DispatchQueue.main, block)
        }
    }

    public func refreshAll() {
        let previousDeviceID = defaultOutputDeviceID
        let newDefault = readDefaultOutputDeviceID()
        defaultOutputDeviceID = newDefault
        defaultOutputDeviceUID = readDeviceUID(deviceID: newDefault)
        outputDevices = readOutputDevices(defaultID: newDefault)
        readMasterVolumeAndMute(for: newDefault, respectLocalDebounce: false)

        if observedDeviceID != newDefault {
            reinstallDeviceListeners(for: newDefault)
        }

        if previousDeviceID != kAudioObjectUnknown && previousDeviceID != newDefault {
            onDefaultDeviceChanged?(newDefault, defaultOutputDeviceUID)
        }
    }

    public func setDefaultOutputDevice(_ deviceID: AudioDeviceID) {
        var id = deviceID
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            size,
            &id
        )
        refreshAll()
    }

    public func setMasterVolume(_ volume: Float, clearDim: Bool = true) {
        let clamped = max(0.0, min(1.0, volume))
        if clearDim && isDimmed {
            isDimmed = false
            preDimVolume = nil
        }
        masterVolume = clamped
        lastLocalVolumeWriteAt = CFAbsoluteTimeGetCurrent()

        let deviceID = defaultOutputDeviceID
        guard deviceID != kAudioObjectUnknown else { return }

        volumeCoalescer.enqueue(deviceID: deviceID, volume: clamped, on: hardwareQueue) { targetID, targetVol in
            Self.writeHardwareVolume(targetVol, deviceID: targetID)
        }
    }

    public func toggleDim() {
        if isDimmed {
            let restore = preDimVolume ?? 0.5
            preDimVolume = nil
            isDimmed = false
            setMasterVolume(restore, clearDim: false)
        } else {
            preDimVolume = masterVolume
            isDimmed = true
            if isMasterMuted {
                setMasterMuted(false)
            }
            let dimTarget: Float = masterVolume > 0.28 ? 0.22 : max(0.05, masterVolume * 0.4)
            setMasterVolume(dimTarget, clearDim: false)
        }
    }

    public func setMasterMuted(_ muted: Bool) {
        isMasterMuted = muted
        lastLocalMuteWriteAt = CFAbsoluteTimeGetCurrent()

        let deviceID = defaultOutputDeviceID
        guard deviceID != kAudioObjectUnknown else { return }

        hardwareQueue.async {
            Self.writeHardwareMute(muted, deviceID: deviceID)
        }
    }

    public func toggleMasterMute() {
        setMasterMuted(!isMasterMuted)
    }

    // MARK: - Off-Main Hardware Writes

    private nonisolated static func writeHardwareVolume(_ clamped: Float, deviceID: AudioDeviceID) {
        var vol = Float32(clamped)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &address) {
            var settable: DarwinBoolean = false
            AudioObjectIsPropertySettable(deviceID, &address, &settable)
            if settable.boolValue {
                AudioObjectSetPropertyData(
                    deviceID,
                    &address,
                    0,
                    nil,
                    UInt32(MemoryLayout<Float32>.size),
                    &vol
                )
                return
            }
        }

        // Fallback to per-channel scalar volume.
        for ch: UInt32 in [0, 1, 2] {
            var chAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(deviceID, &chAddr) {
                var settable: DarwinBoolean = false
                AudioObjectIsPropertySettable(deviceID, &chAddr, &settable)
                if settable.boolValue {
                    AudioObjectSetPropertyData(
                        deviceID,
                        &chAddr,
                        0,
                        nil,
                        UInt32(MemoryLayout<Float32>.size),
                        &vol
                    )
                }
            }
        }
    }

    private nonisolated static func writeHardwareMute(_ muted: Bool, deviceID: AudioDeviceID) {
        var muteVal: UInt32 = muted ? 1 : 0
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &address) {
            var settable: DarwinBoolean = false
            AudioObjectIsPropertySettable(deviceID, &address, &settable)
            if settable.boolValue {
                AudioObjectSetPropertyData(
                    deviceID,
                    &address,
                    0,
                    nil,
                    UInt32(MemoryLayout<UInt32>.size),
                    &muteVal
                )
                return
            }
        }
        // Fallback: mute by setting volume to 0 if device lacks hardware mute property.
        if muted {
            writeHardwareVolume(0.0, deviceID: deviceID)
        }
    }

    // MARK: - CoreAudio Queries

    private func readDefaultOutputDeviceID() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr ? deviceID : kAudioObjectUnknown
    }

    private func readOutputDevices(defaultID: AudioDeviceID) -> [AudioOutputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        ) == noErr, dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = Array(repeating: AudioDeviceID(kAudioObjectUnknown), count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceIDs
        ) == noErr else {
            return []
        }

        return deviceIDs.compactMap { id -> AudioOutputDevice? in
            guard outputChannelCount(deviceID: id) > 0,
                  let uid = readDeviceUID(deviceID: id),
                  let name = readDeviceName(deviceID: id) else {
                return nil
            }
            // Hide private aggregate devices created by VolWin itself.
            if uid.hasPrefix("io.github.kira221100.VolWin.") || name.hasPrefix("VolWin Tap") {
                return nil
            }
            let transport = readTransportType(deviceID: id)
            return AudioOutputDevice(
                id: id,
                uid: uid,
                name: name,
                isDefault: id == defaultID,
                isBluetooth: transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
                isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn
            )
        }
    }

    private func outputChannelCount(deviceID: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return 0
        }
        let rawBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawBuffer.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, rawBuffer) == noErr else {
            return 0
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(rawBuffer.assumingMemoryBound(to: AudioBufferList.self))
        return bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private func readDeviceUID(deviceID: AudioDeviceID) -> String? {
        guard deviceID != kAudioObjectUnknown else { return nil }
        return readCFStringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID)
    }

    private func readDeviceName(deviceID: AudioDeviceID) -> String? {
        readCFStringProperty(deviceID: deviceID, selector: kAudioObjectPropertyName)
    }

    private func readCFStringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr,
              let cfString = value?.takeRetainedValue() else {
            return nil
        }
        return cfString as String
    }

    private func readTransportType(deviceID: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
        return value
    }

    private func readMasterVolumeAndMute(for deviceID: AudioDeviceID, respectLocalDebounce: Bool) {
        guard deviceID != kAudioObjectUnknown else { return }
        let now = CFAbsoluteTimeGetCurrent()

        if !respectLocalDebounce || (now - lastLocalVolumeWriteAt) >= 0.18 {
            var vol: Float32 = masterVolume
            var volSize = UInt32(MemoryLayout<Float32>.size)
            var volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectHasProperty(deviceID, &volAddr),
               AudioObjectGetPropertyData(deviceID, &volAddr, 0, nil, &volSize, &vol) == noErr {
                masterVolume = Float(vol)
            } else {
                for ch: UInt32 in [0, 1] {
                    var chAddr = AudioObjectPropertyAddress(
                        mSelector: kAudioDevicePropertyVolumeScalar,
                        mScope: kAudioDevicePropertyScopeOutput,
                        mElement: ch
                    )
                    if AudioObjectHasProperty(deviceID, &chAddr),
                       AudioObjectGetPropertyData(deviceID, &chAddr, 0, nil, &volSize, &vol) == noErr {
                        masterVolume = Float(vol)
                        break
                    }
                }
            }
        }

        if !respectLocalDebounce || (now - lastLocalMuteWriteAt) >= 0.18 {
            var muteVal: UInt32 = 0
            var muteSize = UInt32(MemoryLayout<UInt32>.size)
            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectHasProperty(deviceID, &muteAddr),
               AudioObjectGetPropertyData(deviceID, &muteAddr, 0, nil, &muteSize, &muteVal) == noErr {
                isMasterMuted = (muteVal != 0)
            }
        }
    }

    // MARK: - Listeners

    private func installSystemListeners() {
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshAll()
            }
        }
        systemListenerBlock = block

        let systemID = AudioObjectID(kAudioObjectSystemObject)
        var defaultAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(systemID, &defaultAddr, DispatchQueue.main, block)
        AudioObjectAddPropertyListenerBlock(systemID, &devicesAddr, DispatchQueue.main, block)
    }

    private func reinstallDeviceListeners(for deviceID: AudioDeviceID) {
        if observedDeviceID != kAudioObjectUnknown, let oldBlock = deviceListenerBlock {
            var volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(observedDeviceID, &volAddr, DispatchQueue.main, oldBlock)
            AudioObjectRemovePropertyListenerBlock(observedDeviceID, &muteAddr, DispatchQueue.main, oldBlock)
        }

        observedDeviceID = deviceID
        guard deviceID != kAudioObjectUnknown else { return }

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.readMasterVolumeAndMute(for: self.defaultOutputDeviceID, respectLocalDebounce: true)
            }
        }
        deviceListenerBlock = block

        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(deviceID, &volAddr, DispatchQueue.main, block)
        AudioObjectAddPropertyListenerBlock(deviceID, &muteAddr, DispatchQueue.main, block)
    }
}
