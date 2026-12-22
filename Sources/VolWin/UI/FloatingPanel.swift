import AppKit
import Combine
import SwiftUI
import VolWinCore

public final class FloatingPanel: NSPanel {
    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }
}

@MainActor
public final class FloatingPanelController: NSObject, NSWindowDelegate, ObservableObject {
    private let mixer: AudioMixerManager
    private let settings: AppSettings
    private var cancellables: Set<AnyCancellable> = []
    private var isProgrammaticMove = false
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?

    private var statusButtonProvider: (() -> NSStatusBarButton?)?
    private var glassBackgroundView: NSView?

    private let panelCornerRadius: CGFloat = 26

    @Published public var isWindowPinned: Bool = false
    @Published public var showSettings: Bool = false
    @Published public private(set) var isPanelVisible: Bool = false

    private lazy var panel: FloatingPanel = {
        let size = computePreferredSize()
        let p = FloatingPanel(contentRect: NSRect(origin: .zero, size: size))
        p.delegate = self
        p.appearance = nil // Follow macOS System Light/Dark automatically

        let rootView = MixerView(
            mixer: mixer,
            settings: settings,
            panelController: self
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.translatesAutoresizingMaskIntoConstraints = true
        hostingView.autoresizingMask = [.width, .height]
        hostingView.frame = NSRect(origin: .zero, size: size)

        let shellView = makeShellView(frame: NSRect(origin: .zero, size: size), contentView: hostingView)
        p.contentView = shellView
        glassBackgroundView = shellView
        return p
    }()

    public init(
        mixer: AudioMixerManager,
        settings: AppSettings,
        statusButtonProvider: (() -> NSStatusBarButton?)? = nil
    ) {
        self.mixer = mixer
        self.settings = settings
        self.statusButtonProvider = statusButtonProvider
        super.init()
        observeLayoutTriggers()
    }

    public var isVisible: Bool {
        panel.isVisible
    }

    public func toggle() {
        if panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    public func show() {
        mixer.systemAudio.refreshAll()
        mixer.refreshApps()

        let size = computePreferredSize()
        let origin = computeOrigin(for: size)

        isProgrammaticMove = true
        panel.setFrame(NSRect(origin: origin, size: size), display: true, animate: false)
        isProgrammaticMove = false

        panel.orderFrontRegardless()
        panel.makeKey()
        isPanelVisible = true
        mixer.setPanelVisible(true)
        installEventMonitors()
    }

    public func hide() {
        removeEventMonitors()
        isPanelVisible = false
        mixer.setPanelVisible(false)
        panel.orderOut(nil)
    }

    public func resetPosition() {
        settings.savedPanelOrigin = nil
        let size = computePreferredSize()
        let origin = computeOrigin(for: size)
        isProgrammaticMove = true
        panel.setFrame(NSRect(origin: origin, size: size), display: true, animate: true)
        isProgrammaticMove = false
    }

    public func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticMove, panel.isVisible else { return }
        settings.savedPanelOrigin = panel.frame.origin
    }

    // MARK: - Dynamic Sizing

    private func computePreferredSize() -> NSSize {
        if showSettings {
            return NSSize(width: 344, height: 312)
        }

        let baseHeight: CGFloat = 316
        let bannerExtra: CGFloat = (mixer.needsAudioPermission || mixer.lastErrorMessage != nil) ? 48 : 0
        let height = baseHeight + bannerExtra

        let width: CGFloat
        if mixer.apps.isEmpty {
            width = 350
        } else {
            width = max(350, min(620, 148 + CGFloat(mixer.apps.count) * 86))
        }

        return NSSize(width: width, height: height)
    }

    private func updatePanelSize(animated: Bool) {
        guard panel.isVisible else { return }
        let targetSize = computePreferredSize()
        let oldFrame = panel.frame
        if abs(oldFrame.height - targetSize.height) < 1.5 && abs(oldFrame.width - targetSize.width) < 1.5 {
            return
        }

        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var newY = oldFrame.maxY - targetSize.height
        if newY < visible.minY + 10 {
            newY = visible.minY + 10
        }
        var newX = oldFrame.minX
        if newX + targetSize.width > visible.maxX - 10 {
            newX = visible.maxX - targetSize.width - 10
        }
        newX = max(visible.minX + 10, newX)

        let newFrame = NSRect(x: newX, y: newY, width: targetSize.width, height: targetSize.height)

        isProgrammaticMove = true
        panel.setFrame(newFrame, display: true, animate: animated)
        isProgrammaticMove = false
    }

    // MARK: - Glass Shell

    private func makeShellView(frame: NSRect, contentView: NSView) -> NSView {
        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView(frame: frame)
            glassView.cornerRadius = panelCornerRadius
            glassView.style = .regular
            glassView.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(0.40)
            glassView.contentView = contentView
            glassView.autoresizingMask = [.width, .height]
            return glassView
        } else {
            let effectView = NSVisualEffectView(frame: frame)
            effectView.material = .hudWindow
            effectView.blendingMode = .behindWindow
            effectView.state = .active
            effectView.wantsLayer = true
            effectView.layer?.cornerRadius = panelCornerRadius
            effectView.layer?.masksToBounds = true
            effectView.layer?.borderWidth = 0.75
            effectView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
            effectView.autoresizingMask = [.width, .height]
            effectView.addSubview(contentView)
            return effectView
        }
    }

    private func observeLayoutTriggers() {
        mixer.$apps
            .map(\.count)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updatePanelSize(animated: true)
            }
            .store(in: &cancellables)

        mixer.$needsAudioPermission
            .combineLatest(mixer.$lastErrorMessage)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.updatePanelSize(animated: true)
            }
            .store(in: &cancellables)

        $showSettings
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updatePanelSize(animated: true)
            }
            .store(in: &cancellables)
    }

    // MARK: - Positioning

    private func computeOrigin(for size: NSSize) -> NSPoint {
        if let saved = settings.savedPanelOrigin, isOriginOnAnyScreen(saved, size: size) {
            return saved
        }

        if let button = statusButtonProvider?(),
           let buttonWindow = button.window {
            let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let screen = buttonWindow.screen ?? NSScreen.main
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            var x = buttonRect.midX - size.width / 2
            var y = buttonRect.minY - size.height - 8
            x = max(visible.minX + 12, min(visible.maxX - size.width - 12, x))
            y = max(visible.minY + 12, min(visible.maxY - size.height - 12, y))
            return NSPoint(x: x, y: y)
        }

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(
            x: visible.maxX - size.width - 20,
            y: visible.maxY - size.height - 20
        )
    }

    private func isOriginOnAnyScreen(_ origin: NSPoint, size: NSSize) -> Bool {
        let rect = NSRect(origin: origin, size: size)
        return NSScreen.screens.contains { $0.visibleFrame.intersects(rect) }
    }

    // MARK: - Dismissal & Esc

    private func installEventMonitors() {
        removeEventMonitors()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.panel.isVisible, !self.isWindowPinned else { return }
                let mouseLocation = NSEvent.mouseLocation
                if !self.panel.frame.contains(mouseLocation) {
                    self.hide()
                }
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            if event.keyCode == 53 { // Escape
                if self.showSettings {
                    self.showSettings = false
                } else {
                    self.hide()
                }
                return nil
            }
            return event
        }
    }

    private func removeEventMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }
}
