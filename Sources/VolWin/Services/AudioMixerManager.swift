import AppKit
import CoreAudio
import Foundation
import SwiftUI
import VolWinCore

@MainActor
public final class AudioMixerManager: ObservableObject {
    @Published public private(set) var apps: [AudioAppEntry] = []
    @Published public private(set) var needsAudioPermission: Bool = false
    @Published public private(set) var lastErrorMessage: String?
    @Published public private(set) var soloedAppID: String?

    public let systemAudio: SystemAudioService
    public let settings: AppSettings

    private let persistence: VolumePersistence
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private var iconCache: [String: NSImage] = [:]
    private var colorCache: [String: Color] = [:]
    private var preSoloMuteStates: [String: Bool] = [:]
    private var activeTaps: [String: AnyObject] = [:] // Holds ProcessTapController on macOS 14.2+
    private var processListListener: AudioObjectPropertyListenerBlock?
    private var meterTimer: Timer?
    private var isPanelVisible: Bool = false

    public init(
        systemAudio: SystemAudioService,
        settings: AppSettings,
        persistence: VolumePersistence = VolumePersistence()
    ) {
        self.systemAudio = systemAudio
        self.settings = settings
        self.persistence = persistence

        self.systemAudio.onDefaultDeviceChanged = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.rebuildAllActiveTaps()
            }
        }

        installProcessListListener()
        refreshApps()
    }

    public func setPanelVisible(_ visible: Bool) {
        isPanelVisible = visible
        if #available(macOS 14.2, *) {
            for (_, value) in activeTaps {
                (value as? ProcessTapController)?.setMeterEnabled(visible)
            }
        }
        if visible {
            updateMeterTimerState()
        } else {
            stopMeterTimer()
            // Zero displayed peaks so reopening starts clean.
            for index in apps.indices where apps[index].peakLevel != 0.0 {
                apps[index].peakLevel = 0.0
            }
        }
    }

    deinit {
        meterTimer?.invalidate()
        if let block = processListListener {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyProcessObjectList,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                DispatchQueue.main,
                block
            )
        }
    }

    public func icon(for app: AudioAppEntry) -> NSImage {
        if let cached = iconCache[app.id] {
            return cached
        }
        var foundIcon: NSImage?
        if let bundleID = app.bundleID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            foundIcon = NSWorkspace.shared.icon(forFile: url.path)
        }
        if foundIcon == nil {
            for pid in app.pids {
                if let running = NSRunningApplication(processIdentifier: pid), let img = running.icon {
                    foundIcon = img
                    break
                }
            }
        }
        let rawImage = foundIcon ?? NSImage(systemSymbolName: "app.fill", accessibilityDescription: app.name) ?? NSImage()
        let image = Self.downsampleIcon(rawImage, pixelSize: 64)
        if iconCache.count >= 64 {
            iconCache.removeAll(keepingCapacity: true)
        }
        iconCache[app.id] = image
        return image
    }

    private static func downsampleIcon(_ image: NSImage, pixelSize: Int) -> NSImage {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return image
        }
        rep.size = NSSize(width: 32, height: 32)
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            ctx.imageInterpolation = .high
            NSGraphicsContext.current = ctx
            image.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32))
        }
        NSGraphicsContext.restoreGraphicsState()

        let result = NSImage(size: NSSize(width: 32, height: 32))
        result.addRepresentation(rep)
        return result
    }

    public func accentColor(for app: AudioAppEntry, isDark: Bool) -> Color {
        let key = "\(app.id)|\(isDark ? "d" : "l")"
        if let cached = colorCache[key] {
            return cached
        }
        let img = icon(for: app)
        let color = IconColorExtractor.extractAccent(from: img, isDark: isDark)
        if colorCache.count >= 64 {
            colorCache.removeAll(keepingCapacity: true)
        }
        colorCache[key] = color
        return color
    }

    public func toggleSolo(for appID: String) {
        if soloedAppID == appID {
            clearSolo()
            return
        }

        if soloedAppID == nil {
            preSoloMuteStates = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0.isMuted) })
        }

        soloedAppID = appID
        for index in apps.indices {
            let shouldMute = (apps[index].id != appID)
            apps[index].isMuted = shouldMute
            syncTap(for: apps[index])
        }
    }

    public func clearSolo() {
        guard soloedAppID != nil else { return }
        soloedAppID = nil
        for index in apps.indices {
            let id = apps[index].id
            apps[index].isMuted = preSoloMuteStates[id] ?? false
            syncTap(for: apps[index])
        }
        preSoloMuteStates.removeAll()
    }

    public func setVolume(_ volume: Float, for appID: String) {
        guard let index = apps.firstIndex(where: { $0.id == appID }) else { return }
        let maxVal = settings.allowBoost ? VolumeCurve.maxBoostSlider : VolumeCurve.unitySlider
        let clamped = max(VolumeCurve.minSlider, min(maxVal, volume))
        apps[index].volume = clamped
        if clamped > 0.005 && apps[index].isMuted {
            apps[index].isMuted = false
        }
        let entry = apps[index]
        if settings.rememberAppVolumes {
            persistence.save(volume: entry.volume, isMuted: entry.isMuted, displayName: entry.name, for: appID)
        }
        syncTap(for: entry)
    }

    public func toggleMute(for appID: String) {
        guard let index = apps.firstIndex(where: { $0.id == appID }) else { return }
        apps[index].isMuted.toggle()
        let entry = apps[index]
        if settings.rememberAppVolumes {
            persistence.save(volume: entry.volume, isMuted: entry.isMuted, displayName: entry.name, for: appID)
        }
        syncTap(for: entry)
    }

    public func resetVolume(for appID: String) {
        guard let index = apps.firstIndex(where: { $0.id == appID }) else { return }
        apps[index].volume = 1.0
        apps[index].isMuted = false
        persistence.remove(for: appID)
        syncTap(for: apps[index])
    }

    public func resetAllAppVolumes() {
        soloedAppID = nil
        preSoloMuteStates.removeAll()
        for index in apps.indices {
            apps[index].volume = 1.0
            apps[index].isMuted = false
        }
        persistence.resetAll()
        teardownAllTaps()
        lastErrorMessage = nil
    }

    public func enforceBoostSetting() {
        guard !settings.allowBoost else { return }
        for index in apps.indices where apps[index].volume > 1.0 {
            apps[index].volume = 1.0
            if settings.rememberAppVolumes {
                persistence.save(volume: 1.0, isMuted: apps[index].isMuted, displayName: apps[index].name, for: apps[index].id)
            }
            syncTap(for: apps[index])
        }
    }

    public func openAudioPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    public func retryAfterPermission() {
        needsAudioPermission = false
        lastErrorMessage = nil
        refreshApps()
        rebuildAllActiveTaps()
    }

    public func teardownAllTaps() {
        if #available(macOS 14.2, *) {
            for (_, value) in activeTaps {
                (value as? ProcessTapController)?.stop()
            }
        }
        activeTaps.removeAll()
        stopMeterTimer()
    }

    public func refreshApps() {
        let discovered = discoverAudioApps()
        let existingByID = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })

        var merged: [AudioAppEntry] = discovered.map { item in
            var entry = item
            if let existing = existingByID[item.id] {
                entry.volume = existing.volume
                entry.isMuted = existing.isMuted
                entry.peakLevel = existing.peakLevel
            } else if settings.rememberAppVolumes, let saved = persistence.state(for: item.id) {
                let maxVal = settings.allowBoost ? VolumeCurve.maxBoostSlider : VolumeCurve.unitySlider
                entry.volume = max(VolumeCurve.minSlider, min(maxVal, saved.volume))
                entry.isMuted = saved.isMuted
            }
            return entry
        }

        // Sort: currently outputting first, then alphabetical.
        merged.sort { lhs, rhs in
            if lhs.isRunningOutput != rhs.isRunningOutput {
                return lhs.isRunningOutput && !rhs.isRunningOutput
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        apps = merged

        // Clean up taps for exited apps, and sync taps for active apps.
        let validIDs = Set(merged.map { $0.id })
        if #available(macOS 14.2, *) {
            for id in Array(activeTaps.keys) where !validIDs.contains(id) {
                (activeTaps.removeValue(forKey: id) as? ProcessTapController)?.stop()
            }
        }
        for entry in merged {
            syncTap(for: entry)
        }
        updateMeterTimerState()
    }

    // MARK: - Process Tap Lifecycle

    private func syncTap(for entry: AudioAppEntry) {
        guard #available(macOS 14.2, *) else {
            lastErrorMessage = "Per-app volume requires macOS 14.2 or later."
            return
        }

        let needsTap = entry.isMuted || abs(entry.volume - 1.0) > 0.005
        guard needsTap, !entry.processObjectIDs.isEmpty else {
            if let existing = activeTaps.removeValue(forKey: entry.id) as? ProcessTapController {
                existing.stop()
                updateMeterTimerState()
            }
            return
        }

        guard let outputUID = systemAudio.defaultOutputDeviceUID, !outputUID.isEmpty else {
            return
        }

        let gain: Float = entry.isMuted ? 0.0 : VolumeCurve.sliderToGain(entry.volume, allowBoost: settings.allowBoost)

        if let existing = activeTaps[entry.id] as? ProcessTapController,
           existing.outputDeviceUID == outputUID,
           Set(existing.processObjectIDs) == Set(entry.processObjectIDs) {
            existing.updateGain(gain)
            return
        }

        // Tear down stale tap and create a new one.
        (activeTaps.removeValue(forKey: entry.id) as? ProcessTapController)?.stop()

        let controller = ProcessTapController(
            groupID: entry.id,
            processObjectIDs: entry.processObjectIDs,
            outputDeviceUID: outputUID,
            initialGain: gain,
            meterEnabled: isPanelVisible
        )
        do {
            try controller.start()
            activeTaps[entry.id] = controller
            needsAudioPermission = false
            lastErrorMessage = nil
            updateMeterTimerState()
        } catch ProcessTapError.permissionDenied {
            needsAudioPermission = true
            lastErrorMessage = "Grant System Audio Recording access so VolWin can adjust app volumes."
        } catch {
            lastErrorMessage = "Couldn't adjust volume for \(entry.name) (\(error))."
        }
    }

    private func rebuildAllActiveTaps() {
        for entry in apps {
            let needsTap = entry.isMuted || abs(entry.volume - 1.0) > 0.005
            if needsTap {
                if #available(macOS 14.2, *) {
                    (activeTaps.removeValue(forKey: entry.id) as? ProcessTapController)?.stop()
                }
                syncTap(for: entry)
            }
        }
    }

    // MARK: - CoreAudio Process Discovery

    private func discoverAudioApps() -> [AudioAppEntry] {
        guard #available(macOS 14.2, *) else {
            return []
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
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

        let count = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        var processIDs = Array(repeating: AudioObjectID(kAudioObjectUnknown), count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &processIDs
        ) == noErr else {
            return []
        }

        struct GroupBucket {
            var bundleID: String?
            var name: String
            var pids: [pid_t] = []
            var objectIDs: [AudioObjectID] = []
            var isRunningOutput: Bool = false
        }

        var buckets: [String: GroupBucket] = [:]

        for objID in processIDs where objID != kAudioObjectUnknown {
            let pid = readProcessPID(objectID: objID)
            guard pid > 0, pid != ownPID else { continue }

            let rawBundleID = readProcessBundleID(objectID: objID)
            let runningOutput = readProcessIsRunningOutput(objectID: objID)

            if !settings.showInactiveApps && !runningOutput {
                continue
            }

            let runningApp = NSRunningApplication(processIdentifier: pid)
            let canonicalBundle = AppGrouping.canonicalBundleID(for: rawBundleID ?? runningApp?.bundleIdentifier)

            let resolvedName: String = {
                if let canonicalBundle,
                   let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: canonicalBundle),
                   let bundle = Bundle(url: url),
                   let display = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                        ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String),
                   !display.isEmpty {
                    return display
                }
                if let appName = runningApp?.localizedName, !appName.isEmpty {
                    return appName
                }
                if let canonicalBundle, let last = canonicalBundle.split(separator: ".").last {
                    return String(last)
                }
                return "Process \(pid)"
            }()

            let key = AppGrouping.groupID(bundleID: rawBundleID ?? runningApp?.bundleIdentifier, pid: pid, fallbackName: resolvedName)
            var bucket = buckets[key] ?? GroupBucket(bundleID: canonicalBundle, name: resolvedName)
            if bucket.bundleID == nil {
                bucket.bundleID = canonicalBundle
            }
            if !bucket.pids.contains(pid) {
                bucket.pids.append(pid)
            }
            bucket.objectIDs.append(objID)
            if runningOutput {
                bucket.isRunningOutput = true
            }
            buckets[key] = bucket
        }

        return buckets.map { key, bucket in
            AudioAppEntry(
                id: key,
                bundleID: bucket.bundleID,
                name: bucket.name,
                pids: bucket.pids,
                processObjectIDs: bucket.objectIDs,
                volume: 1.0,
                isMuted: false,
                isRunningOutput: bucket.isRunningOutput,
                peakLevel: 0.0
            )
        }
    }

    private func readProcessPID(objectID: AudioObjectID) -> pid_t {
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &pid)
        return status == noErr ? pid : 0
    }

    private func readProcessBundleID(objectID: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value) == noErr,
              let cfString = value?.takeRetainedValue() else {
            return nil
        }
        return cfString as String
    }

    private func readProcessIsRunningOutput(objectID: AudioObjectID) -> Bool {
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &running) == noErr else {
            return false
        }
        return running != 0
    }

    // MARK: - Listeners & Metering

    private func installProcessListListener() {
        guard #available(macOS 14.2, *) else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Skip expensive process/bundle lookups when hidden with no active taps.
                guard self.isPanelVisible || !self.activeTaps.isEmpty else { return }
                self.refreshApps()
            }
        }
        processListListener = block

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
    }

    private func updateMeterTimerState() {
        if isPanelVisible && !activeTaps.isEmpty {
            if meterTimer == nil {
                let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12.0, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.updatePeakMeters()
                    }
                }
                timer.tolerance = 0.03
                meterTimer = timer
            }
        } else {
            stopMeterTimer()
        }
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func updatePeakMeters() {
        guard #available(macOS 14.2, *), !activeTaps.isEmpty else { return }
        var changed = false
        for index in apps.indices {
            let id = apps[index].id
            if let tap = activeTaps[id] as? ProcessTapController {
                let peak = apps[index].isMuted ? 0.0 : tap.peakLevel
                if abs(apps[index].peakLevel - peak) > 0.01 {
                    apps[index].peakLevel = peak
                    changed = true
                }
            } else if apps[index].peakLevel > 0.0 {
                apps[index].peakLevel = 0.0
                changed = true
            }
        }
        if changed {
            objectWillChange.send()
        }
    }
}
