import AppKit
import SwiftUI
import VolWinCore

public struct MixerView: View {
    @ObservedObject var mixer: AudioMixerManager
    @ObservedObject var systemAudio: SystemAudioService
    @ObservedObject var settings: AppSettings
    @ObservedObject var panelController: FloatingPanelController
    @Environment(\.colorScheme) private var colorScheme
    @State private var didResetVolumes = false
    @State private var draggingChannelID: String?

    public init(
        mixer: AudioMixerManager,
        settings: AppSettings,
        panelController: FloatingPanelController
    ) {
        self.mixer = mixer
        self._systemAudio = ObservedObject(wrappedValue: mixer.systemAudio)
        self.settings = settings
        self.panelController = panelController
    }

    private var hasActiveAudio: Bool {
        mixer.apps.contains(where: { $0.isRunningOutput && !$0.isMuted })
    }

    private var masterPeakLevel: Float {
        guard !systemAudio.isMasterMuted else { return 0 }
        let appMax = mixer.apps.filter { !$0.isMuted }.map(\.peakLevel).max() ?? 0
        return min(1.0, appMax * systemAudio.masterVolume)
    }

    private var masterAccent: Color {
        colorScheme == .dark ? Color(red: 0.78, green: 0.86, blue: 0.96) : Color(red: 0.24, green: 0.42, blue: 0.62)
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar

            if !panelController.showSettings {
                if mixer.needsAudioPermission {
                    permissionBanner
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                } else if let errorMsg = mixer.lastErrorMessage {
                    errorBanner(errorMsg)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                }
            }

            if panelController.showSettings {
                settingsContent
            } else {
                faderConsole
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            Color(nsColor: .windowBackgroundColor)
                .opacity(colorScheme == .dark ? 0.22 : 0.28)
                .ignoresSafeArea()
        )
    }

    // MARK: - Draggable Header

    private var headerBar: some View {
        ZStack {
            // Explicit AppKit drag region behind interactive controls.
            WindowDragArea()

            VStack(spacing: 7) {
                Capsule()
                    .fill(Color.primary.opacity(0.24))
                    .frame(width: 36, height: 4)
                    .allowsHitTesting(false)

                HStack(spacing: 8) {
                    if panelController.showSettings {
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                panelController.showSettings = false
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text("Controls")
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            .foregroundStyle(Color.primary)
                        }
                        .buttonStyle(.plain)
                    } else {
                        outputDevicePill

                        if mixer.soloedAppID != nil {
                            Button {
                                mixer.clearSolo()
                                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                            } label: {
                                HStack(spacing: 3) {
                                    Text("SOLO")
                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .bold))
                                }
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.orange))
                            }
                            .buttonStyle(.plain)
                            .help("Clear Solo and restore muted apps")
                        }
                    }

                    Spacer(minLength: 6)

                    VolGlassGroup(spacing: 6) {
                        HStack(spacing: 6) {
                            if !panelController.showSettings {
                                Button {
                                    systemAudio.toggleDim()
                                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                                } label: {
                                    Text("DIM")
                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(
                                            systemAudio.isDimmed
                                                ? Color(red: 0.90, green: 0.62, blue: 0.28)
                                                : Color.primary.opacity(0.76)
                                        )
                                        .padding(.horizontal, 8)
                                        .frame(height: 26)
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .help(systemAudio.isDimmed ? "Restore previous master volume" : "Dim master volume (22%) for quick conversations")
                                .volGlassControl(
                                    style: .regular,
                                    in: Capsule(),
                                    tint: systemAudio.isDimmed ? Color(red: 0.85, green: 0.56, blue: 0.24).opacity(0.24) : nil,
                                    interactive: true
                                )

                                headerCircleButton(
                                    symbol: panelController.isWindowPinned ? "pin.fill" : "pin",
                                    help: panelController.isWindowPinned ? "Unpin Window" : "Keep Window Open",
                                    active: panelController.isWindowPinned
                                ) {
                                    panelController.isWindowPinned.toggle()
                                }
                            }

                            headerCircleButton(
                                symbol: panelController.showSettings ? "checkmark" : "slider.horizontal.3",
                                help: panelController.showSettings ? "Done" : "Controls",
                                active: panelController.showSettings
                            ) {
                                withAnimation(.snappy(duration: 0.2)) {
                                    panelController.showSettings.toggle()
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.top, 9)
            .padding(.bottom, 10)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var outputDevicePill: some View {
        Menu {
            ForEach(systemAudio.outputDevices) { device in
                Button {
                    systemAudio.setDefaultOutputDevice(device.id)
                } label: {
                    HStack {
                        Label(device.name, systemImage: deviceIcon(device))
                        if device.isDefault {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                if hasActiveAudio {
                    MiniEqBadge(color: masterAccent, isActive: panelController.isPanelVisible)
                } else {
                    Image(systemName: currentDeviceIcon)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(currentDeviceName)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Color.secondary)
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(maxWidth: 196, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: true, vertical: false)
        .volGlassControl(
            style: .regular,
            in: Capsule(),
            tint: nil,
            interactive: true
        )
    }

    private func headerCircleButton(
        symbol: String,
        help: String,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? Color.accentColor : Color.primary.opacity(0.82))
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .volGlassControl(
            style: .regular,
            in: Circle(),
            tint: active ? Color.accentColor.opacity(0.24) : nil,
            interactive: true
        )
    }

    // MARK: - Banners

    private var permissionBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform.badge.exclamationmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.orange)
            Text("Enable System Audio Recording to control apps.")
                .font(.system(size: 11))
                .foregroundStyle(Color.primary.opacity(0.9))
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Open") {
                mixer.openAudioPermissionSettings()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.14))
        )
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.orange)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(Color.primary.opacity(0.85))
                .lineLimit(2)
            Spacer()
            Button("Retry") {
                mixer.retryAfterPermission()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.08))
        )
    }

    // MARK: - Studio Fader Console

    private var faderConsole: some View {
        HStack(alignment: .center, spacing: 0) {
            StudioFaderChannel(
                title: "Master",
                value: Binding(
                    get: { systemAudio.isMasterMuted ? 0 : systemAudio.masterVolume },
                    set: { newVal in
                        if systemAudio.isMasterMuted && newVal > 0.005 {
                            systemAudio.setMasterMuted(false)
                        }
                        systemAudio.setMasterVolume(newVal)
                    }
                ),
                range: 0.0...1.0,
                isMuted: systemAudio.isMasterMuted,
                isSoloed: false,
                showSoloControl: false,
                showScaleLabels: true,
                peakLevel: masterPeakLevel,
                accentColor: masterAccent,
                allowBoost: false,
                isDimmedByFocus: draggingChannelID != nil && draggingChannelID != "__master__",
                onDraggingChanged: { dragging in
                    withAnimation(.easeOut(duration: 0.14)) {
                        draggingChannelID = dragging ? "__master__" : (draggingChannelID == "__master__" ? nil : draggingChannelID)
                    }
                },
                onToggleMute: { systemAudio.toggleMasterMute() },
                onToggleSolo: nil,
                onReset: {
                    systemAudio.setMasterMuted(false)
                    systemAudio.setMasterVolume(1.0)
                }
            ) {
                masterIconBadge
            }
            .frame(width: 96)
            .padding(.leading, 10)

            Rectangle()
                .fill(Color.primary.opacity(0.11))
                .frame(width: 0.5, height: 210)
                .padding(.horizontal, 8)

            if mixer.apps.isEmpty {
                VStack(spacing: 10) {
                    BreathingWaveView(isActive: panelController.isPanelVisible)
                        .frame(width: 112, height: 42)
                    Text("No apps playing")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.trailing, 14)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .center, spacing: 6) {
                        ForEach(mixer.apps) { app in
                            let appColor = mixer.accentColor(for: app, isDark: colorScheme == .dark)
                            StudioFaderChannel(
                                title: app.name,
                                value: Binding(
                                    get: { app.isMuted ? 0 : app.volume },
                                    set: { mixer.setVolume($0, for: app.id) }
                                ),
                                range: 0.0...(settings.allowBoost ? VolumeCurve.maxBoostSlider : VolumeCurve.unitySlider),
                                isMuted: app.isMuted,
                                isSoloed: mixer.soloedAppID == app.id,
                                showSoloControl: true,
                                showScaleLabels: false,
                                peakLevel: app.peakLevel,
                                accentColor: appColor,
                                allowBoost: settings.allowBoost,
                                isDimmedByFocus: draggingChannelID != nil && draggingChannelID != app.id,
                                onDraggingChanged: { dragging in
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        draggingChannelID = dragging ? app.id : (draggingChannelID == app.id ? nil : draggingChannelID)
                                    }
                                },
                                onToggleMute: { mixer.toggleMute(for: app.id) },
                                onToggleSolo: {
                                    mixer.toggleSolo(for: app.id)
                                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                                },
                                onReset: { mixer.resetVolume(for: app.id) }
                            ) {
                                appIconBadge(app: app)
                            }
                            .frame(width: 80)
                            .contextMenu {
                                Button(mixer.soloedAppID == app.id ? "Clear Solo" : "Solo \(app.name)") {
                                    mixer.toggleSolo(for: app.id)
                                }
                                Button(app.isMuted ? "Unmute" : "Mute") {
                                    mixer.toggleMute(for: app.id)
                                }
                                Button("Reset to 100%") {
                                    mixer.resetVolume(for: app.id)
                                }
                                if settings.allowBoost {
                                    Button("Boost to 150%") {
                                        mixer.setVolume(1.5, for: app.id)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.trailing, 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.bottom, 12)
    }

    private var masterIconBadge: some View {
        ZStack {
            Circle()
                .fill(systemAudio.isMasterMuted ? Color.red.opacity(0.20) : Color.primary.opacity(0.11))
                .frame(width: 28, height: 28)
            Image(systemName: masterSpeakerSymbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(systemAudio.isMasterMuted ? Color.red : Color.primary)
        }
    }

    private func appIconBadge(app: AudioAppEntry) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Image(nsImage: mixer.icon(for: app))
                .resizable()
                .interpolation(.high)
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .opacity(app.isMuted ? 0.50 : 1.0)

            if app.isMuted {
                Image(systemName: "speaker.slash.fill")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(Color.white)
                    .padding(3)
                    .background(Circle().fill(Color.red))
                    .offset(x: 4, y: 4)
            } else if app.isRunningOutput {
                Circle()
                    .fill(Color.green)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.2))
                    .offset(x: 2, y: 2)
            }
        }
    }

    // MARK: - Control Center Tile Settings

    private var settingsContent: some View {
        VStack(spacing: 12) {
            VolGlassGroup(spacing: 8) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    SettingsModuleTile(
                        title: "200% Boost",
                        subtitle: "Amplify quiet apps",
                        symbol: "speaker.plus.fill",
                        isActive: settings.allowBoost,
                        activeColor: Color(red: 0.78, green: 0.54, blue: 0.28)
                    ) {
                        settings.allowBoost.toggle()
                        mixer.enforceBoostSetting()
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }

                    SettingsModuleTile(
                        title: "Idle Apps",
                        subtitle: "Show silent apps",
                        symbol: "waveform.path",
                        isActive: settings.showInactiveApps,
                        activeColor: Color(red: 0.30, green: 0.58, blue: 0.60)
                    ) {
                        settings.showInactiveApps.toggle()
                        mixer.refreshApps()
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }

                    SettingsModuleTile(
                        title: "Launch at Login",
                        subtitle: "Open with macOS",
                        symbol: "power",
                        isActive: settings.launchAtLogin,
                        activeColor: Color(red: 0.34, green: 0.62, blue: 0.46)
                    ) {
                        settings.setLaunchAtLogin(!settings.launchAtLogin)
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }

                    SettingsModuleTile(
                        title: "Save Levels",
                        subtitle: "Remember per app",
                        symbol: "bookmark.fill",
                        isActive: settings.rememberAppVolumes,
                        activeColor: Color(red: 0.36, green: 0.52, blue: 0.72)
                    ) {
                        settings.rememberAppVolumes.toggle()
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                }
            }

            // Sculpted Keycap Shortcut Picker
            VStack(alignment: .leading, spacing: 6) {
                Text("SHORTCUT")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.secondary)
                    .padding(.leading, 2)

                HStack(spacing: 6) {
                    ForEach(HotKeyPreset.allCases) { preset in
                        let selected = settings.hotKeyPreset == preset
                        Button {
                            settings.hotKeyPreset = preset
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                        } label: {
                            Text(preset.displayName)
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(selected ? Color.primary : Color.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(
                                            selected
                                                ? Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.12)
                                                : Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                        )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(
                                            selected ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.14),
                                            lineWidth: selected ? 1.4 : 0.75
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Action Pills
            HStack(spacing: 8) {
                Button {
                    panelController.resetPosition()
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                } label: {
                    Label("Reset Position", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .background(
                    Capsule().fill(Color.primary.opacity(0.08))
                )
                .overlay(
                    Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.7)
                )

                Button {
                    mixer.resetAllAppVolumes()
                    didResetVolumes = true
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        didResetVolumes = false
                    }
                } label: {
                    Label(didResetVolumes ? "Done" : "Reset Volumes", systemImage: didResetVolumes ? "checkmark" : "arrow.counterclockwise")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(didResetVolumes ? Color.green : Color.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .background(
                    Capsule().fill((didResetVolumes ? Color.green : Color.red).opacity(0.12))
                )
                .overlay(
                    Capsule().strokeBorder((didResetVolumes ? Color.green : Color.red).opacity(0.28), lineWidth: 0.7)
                )
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 14)
    }

    // MARK: - Helpers

    private var currentDeviceName: String {
        systemAudio.outputDevices.first(where: { $0.isDefault })?.name ?? "Output"
    }

    private var currentDeviceIcon: String {
        guard let dev = systemAudio.outputDevices.first(where: { $0.isDefault }) else {
            return "speaker.wave.2"
        }
        return deviceIcon(dev)
    }

    private func deviceIcon(_ device: AudioOutputDevice) -> String {
        if device.isBluetooth { return "airpodspro" }
        if device.isBuiltIn { return "laptopcomputer" }
        return "hifispeaker"
    }

    private var masterSpeakerSymbol: String {
        if systemAudio.isMasterMuted || systemAudio.masterVolume <= 0.005 {
            return "speaker.slash.fill"
        }
        if systemAudio.masterVolume < 0.35 { return "speaker.wave.1.fill" }
        if systemAudio.masterVolume < 0.75 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}

private struct BreathingWaveView: View {
    let isActive: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !isActive)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let midY = size.height / 2
                let width = size.width

                func drawWave(amplitude: CGFloat, freq: CGFloat, speed: Double, phaseOffset: Double, opacity: Double, lineWidth: CGFloat) {
                    var path = Path()
                    let steps = Int(width)
                    for x in 0...steps {
                        let nx = CGFloat(x) / max(1, width)
                        // Taper smoothly at edges
                        let envelope = sin(nx * .pi)
                        let y = midY + sin((nx * freq * .pi * 2) + CGFloat(t * speed + phaseOffset)) * amplitude * envelope
                        if x == 0 {
                            path.move(to: CGPoint(x: CGFloat(x), y: y))
                        } else {
                            path.addLine(to: CGPoint(x: CGFloat(x), y: y))
                        }
                    }
                    ctx.stroke(
                        path,
                        with: .color(Color.primary.opacity(opacity)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                    )
                }

                let breath = 0.85 + 0.15 * sin(t * 1.1)
                drawWave(amplitude: 11 * breath, freq: 1.6, speed: 0.9, phaseOffset: 0.0, opacity: 0.24, lineWidth: 1.5)
                drawWave(amplitude: 7 * breath, freq: 2.2, speed: -0.6, phaseOffset: 1.4, opacity: 0.12, lineWidth: 1.0)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Animated Mini EQ Badge

private struct MiniEqBadge: View {
    let color: Color
    let isActive: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.14, paused: !isActive)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<3, id: \.self) { idx in
                    let wave = abs(sin(t * (3.2 + Double(idx) * 0.9) + Double(idx) * 1.3))
                    Capsule()
                        .fill(color)
                        .frame(width: 2, height: CGFloat(3.5 + wave * 7.5))
                }
            }
            .frame(width: 11, height: 11, alignment: .bottom)
        }
    }
}

// MARK: - Control Center Settings Tile

private struct SettingsModuleTile: View {
    let title: String
    let subtitle: String
    let symbol: String
    let isActive: Bool
    let activeColor: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    ZStack {
                        Circle()
                            .fill(isActive ? activeColor : Color.primary.opacity(0.11))
                            .frame(width: 28, height: 28)
                        Image(systemName: symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isActive ? Color.white : Color.primary.opacity(0.72))
                    }
                    Spacer()
                    Text(isActive ? "ON" : "OFF")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(isActive ? activeColor : Color.secondary.opacity(0.75))
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        isActive
                            ? activeColor.opacity(colorScheme == .dark ? 0.12 : 0.10)
                            : Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.04)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isActive ? activeColor.opacity(0.32) : Color.primary.opacity(0.09),
                        lineWidth: isActive ? 1.0 : 0.7
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Studio Hardware Fader Channel

private struct StudioFaderChannel<IconContent: View>: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let isMuted: Bool
    let isSoloed: Bool
    let showSoloControl: Bool
    let showScaleLabels: Bool
    let peakLevel: Float
    let accentColor: Color
    let allowBoost: Bool
    let isDimmedByFocus: Bool
    let onDraggingChanged: (Bool) -> Void
    let onToggleMute: () -> Void
    let onToggleSolo: (() -> Void)?
    let onReset: () -> Void
    @ViewBuilder let iconContent: () -> IconContent

    @Environment(\.colorScheme) private var colorScheme
    @State private var isDragging = false
    @State private var isHovered = false
    @State private var lastDetentHit = false

    private let channelHeight: CGFloat = 154
    private let trackWidth: CGFloat = 42
    private let capHeight: CGFloat = 14
    private let segmentCount = 10

    private var normalized: CGFloat {
        if isMuted { return 0 }
        let span = max(0.0001, range.upperBound - range.lowerBound)
        return CGFloat(max(0, min(1, (value - range.lowerBound) / span)))
    }

    private var isBoosted: Bool {
        !isMuted && value > 1.01
    }

    private var readoutText: String {
        if isMuted || value <= 0.001 {
            return "Mute"
        }
        return VolumeCurve.displayPercentage(value, isMuted: false)
    }

    private var effectiveFillColor: Color {
        if isBoosted { return Color.orange }
        return accentColor
    }

    private var unityNormalized: CGFloat? {
        guard allowBoost, range.upperBound > 1.0 else { return nil }
        return CGFloat((1.0 - range.lowerBound) / (range.upperBound - range.lowerBound))
    }

    var body: some View {
        VStack(spacing: 8) {
            // Top readout
            Text(readoutText)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(isMuted ? Color.secondary : (isBoosted ? Color.orange : Color.primary.opacity(0.90)))
                .frame(height: 14)

            // Center Fader Assembly: Ticks + Channel/Cap + LED Meter
            HStack(alignment: .center, spacing: 5) {
                // Micro-etched tick marks (+ faint studio labels on Master)
                GeometryReader { _ in
                    ZStack(alignment: .trailing) {
                        ForEach(tickMarks, id: \.self) { t in
                            let isUnity = allowBoost && abs(t - 0.5) < 0.01
                            let yPos = channelHeight * (1.0 - t)
                            HStack(spacing: 3) {
                                if showScaleLabels, let label = scaleLabel(for: t) {
                                    Text(label)
                                        .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(Color.primary.opacity(0.36))
                                        .fixedSize()
                                }
                                Capsule()
                                    .fill(Color.primary.opacity(isUnity ? 0.45 : 0.18))
                                    .frame(width: isUnity ? 7 : 4, height: isUnity ? 1.5 : 1)
                            }
                            .frame(width: showScaleLabels ? 24 : 8, alignment: .trailing)
                            .position(x: showScaleLabels ? 12 : 4, y: yPos)
                        }
                    }
                }
                .frame(width: showScaleLabels ? 24 : 8, height: channelHeight)

                // Recessed channel + liquid fill + machined fader cap
                GeometryReader { geo in
                    let h = geo.size.height
                    let w = geo.size.width
                    let travel = max(1, h - capHeight)
                    let capCenterY = h - (capHeight / 2) - (travel * normalized)
                    let fillHeight = h - capCenterY

                    ZStack(alignment: .bottom) {
                        // Subtle recessed well with carved inner shadow
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(colorScheme == .dark ? Color.black.opacity(0.34) : Color.black.opacity(0.085))
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [
                                                Color.black.opacity(colorScheme == .dark ? 0.45 : 0.18),
                                                Color.clear,
                                                Color.white.opacity(colorScheme == .dark ? 0.08 : 0.35)
                                            ],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        ),
                                        lineWidth: 1.0
                                    )
                            )
                            .overlay(alignment: .top) {
                                LinearGradient(
                                    colors: [Color.black.opacity(colorScheme == .dark ? 0.24 : 0.09), Color.clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(height: 10)
                            }

                        // Soft icon-tinted liquid fill
                        if fillHeight > 2 && !isMuted {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            effectiveFillColor.opacity(colorScheme == .dark ? 0.28 : 0.24),
                                            effectiveFillColor.opacity(colorScheme == .dark ? 0.52 : 0.46)
                                        ],
                                        startPoint: .bottom,
                                        endPoint: .top
                                    )
                                )
                                .frame(height: min(h, fillHeight))
                        }

                        // Unity 100% horizontal etched line inside well
                        if let unity = unityNormalized {
                            Capsule()
                                .fill(Color.primary.opacity(0.28))
                                .frame(width: w - 12, height: 1)
                                .position(x: w / 2, y: h * (1.0 - unity))
                                .allowsHitTesting(false)
                        }

                        // Machined Liquid Glass / metallic fader cap
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: colorScheme == .dark
                                        ? [Color(white: 0.88), Color(white: 0.76)]
                                        : [Color(white: 0.98), Color(white: 0.90)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: w - 8, height: capHeight)
                            .overlay(
                                Capsule()
                                    .fill(Color.black.opacity(0.28))
                                    .frame(width: 14, height: 2)
                            )
                            .overlay(alignment: .top) {
                                Capsule()
                                    .fill(Color.white.opacity(colorScheme == .dark ? 0.65 : 0.90))
                                    .frame(width: w - 16, height: 0.75)
                                    .padding(.top, 1.5)
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.65), lineWidth: 0.7)
                            )
                            .shadow(
                                color: Color.black.opacity(isDragging ? 0.40 : (isHovered ? 0.30 : 0.22)),
                                radius: isDragging ? 5.5 : (isHovered ? 3.5 : 2.5),
                                y: 1.5
                            )
                            .scaleEffect(isDragging ? 1.05 : (isHovered ? 1.02 : 1.0))
                            .animation(.snappy(duration: 0.12), value: isDragging)
                            .animation(.easeOut(duration: 0.12), value: isHovered)
                            .position(x: w / 2, y: capCenterY)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { gesture in
                                if !isDragging {
                                    isDragging = true
                                    onDraggingChanged(true)
                                }
                                let clampedY = max(capHeight / 2, min(h - capHeight / 2, gesture.location.y))
                                let ratio = Float(max(0, min(1, 1.0 - ((clampedY - capHeight / 2) / travel))))
                                var next = range.lowerBound + ratio * (range.upperBound - range.lowerBound)

                                let hitUnity = allowBoost && abs(next - 1.0) < 0.035
                                let hitZero = next <= 0.005
                                if hitUnity { next = 1.0 }
                                else if hitZero { next = 0.0 }

                                let hitDetent = hitUnity || hitZero
                                if hitDetent && !lastDetentHit {
                                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                                }
                                lastDetentHit = hitDetent
                                value = next
                            }
                            .onEnded { _ in
                                isDragging = false
                                lastDetentHit = false
                                onDraggingChanged(false)
                            }
                    )
                    .simultaneousGesture(
                        TapGesture(count: 2).onEnded {
                            onReset()
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                        }
                    )
                    .overlay(
                        ScrollWheelOverlay { delta in
                            let step = Float(delta) * 0.03
                            let next = max(range.lowerBound, min(range.upperBound, (isMuted ? 0 : value) + step))
                            value = next
                        }
                        .allowsHitTesting(false)
                    )
                }
                .frame(width: trackWidth, height: channelHeight)

                // 10-segment live LED peak meter
                VStack(spacing: 3) {
                    ForEach((0..<segmentCount).reversed(), id: \.self) { index in
                        let threshold = Float(index + 1) / Float(segmentCount)
                        let isLit = !isMuted && peakLevel >= (threshold - 0.04)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(isLit ? ledColor(for: index) : Color.primary.opacity(0.11))
                            .frame(width: 4, height: (channelHeight - CGFloat(segmentCount - 1) * 3) / CGFloat(segmentCount))
                    }
                }
                .frame(width: 5, height: channelHeight)
                .animation(.linear(duration: 0.08), value: peakLevel)
            }

            // Bottom icon (click to mute) + title + hover/active Solo pill
            VStack(spacing: 4) {
                Button(action: onToggleMute) {
                    VStack(spacing: 4) {
                        iconContent()
                        Text(title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isMuted ? Color.secondary : Color.primary.opacity(0.92))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isMuted ? "Unmute \(title)" : "Mute \(title)")

                if showSoloControl, let onToggleSolo {
                    Button(action: onToggleSolo) {
                        Text("S")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .foregroundStyle(isSoloed ? Color.white : Color.secondary)
                            .frame(width: 20, height: 15)
                            .background(
                                Capsule()
                                    .fill(isSoloed ? Color.orange : Color.primary.opacity(0.10))
                            )
                    }
                    .buttonStyle(.plain)
                    .opacity(isSoloed || isHovered ? 1.0 : 0.0)
                    .animation(.easeOut(duration: 0.14), value: isHovered)
                    .help(isSoloed ? "Clear Solo" : "Solo \(title) (mute all other apps)")
                } else {
                    Color.clear.frame(height: 15)
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(isHovered ? 0.065 : 0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    isSoloed
                        ? Color(red: 0.85, green: 0.56, blue: 0.28).opacity(0.55)
                        : Color.primary.opacity(isHovered ? 0.14 : 0.08),
                    lineWidth: isSoloed ? 1.2 : 0.75
                )
        )
        .opacity(isDimmedByFocus ? 0.62 : 1.0)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private var tickMarks: [CGFloat] {
        allowBoost ? [0.0, 0.25, 0.5, 0.75, 1.0] : [0.0, 0.5, 1.0]
    }

    private func scaleLabel(for tick: CGFloat) -> String? {
        if abs(tick - 1.0) < 0.01 { return "100" }
        if abs(tick - 0.5) < 0.01 { return "50" }
        if abs(tick - 0.0) < 0.01 { return "0" }
        return nil
    }

    private func ledColor(for index: Int) -> Color {
        if index >= 8 { return Color(red: 0.82, green: 0.44, blue: 0.42).opacity(0.82) } // Dusty coral
        if index >= 6 { return Color(red: 0.82, green: 0.66, blue: 0.36).opacity(0.82) } // Warm sand-amber
        return Color(red: 0.42, green: 0.68, blue: 0.52).opacity(0.82)                  // Soft sage-green
    }
}

// MARK: - Explicit AppKit Window Drag Area

private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragNSView {
        DragNSView()
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}

    final class DragNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

// MARK: - Scroll-Wheel Support

private struct ScrollWheelOverlay: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> ScrollCaptureView {
        let view = ScrollCaptureView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: ScrollCaptureView, context: Context) {
        nsView.onScroll = onScroll
    }

    final class ScrollCaptureView: NSView {
        private enum AxisLock {
            case none
            case horizontal
            case vertical
        }

        var onScroll: ((CGFloat) -> Void)?
        private var monitor: Any?
        private var axisLock: AxisLock = .none

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil && monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self else { return event }
                    return self.handleScroll(event)
                }
            } else if window == nil, let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
                self.axisLock = .none
            }
        }

        private func handleScroll(_ event: NSEvent) -> NSEvent? {
            guard let win = self.window, win.isVisible, event.window === win else {
                return event
            }

            // Never adjust volume during trackpad inertia so horizontal momentum
            // scrolling never nudges faders passing underneath the cursor.
            if event.momentumPhase != [] {
                if event.momentumPhase == .ended || event.momentumPhase == .cancelled {
                    axisLock = .none
                }
                return event
            }

            // Reset axis lock at gesture boundaries.
            if event.phase == .began {
                axisLock = .none
            } else if event.phase == .ended || event.phase == .cancelled {
                axisLock = .none
                return event
            }

            let dx = abs(event.scrollingDeltaX)
            let dy = abs(event.scrollingDeltaY)

            // Discrete mouse wheels (no gesture phase).
            if !event.hasPreciseScrollingDeltas {
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point), dy > dx, dy > 0.01 else {
                    return event
                }
                self.onScroll?(event.scrollingDeltaY)
                return nil
            }

            // Pass through if already locked to horizontal scrolling.
            if axisLock == .horizontal {
                return event
            }

            // Decide axis lock on the first meaningful delta.
            if axisLock == .none {
                if dx >= dy * 0.75 && dx > 0.1 {
                    axisLock = .horizontal
                    return event
                }
                if dy < 0.8 {
                    return event
                }
                if dy > dx * 1.6 {
                    axisLock = .vertical
                } else {
                    axisLock = .horizontal
                    return event
                }
            }

            // Locked to vertical: only consume if cursor is inside this fader.
            let point = self.convert(event.locationInWindow, from: nil)
            guard self.bounds.contains(point) else {
                return event
            }

            let delta = event.scrollingDeltaY * 0.12
            if abs(delta) > 0.01 {
                self.onScroll?(delta)
                return nil
            }
            return event
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}
