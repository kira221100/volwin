import AppKit
import Combine
import Foundation

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private let systemAudio = SystemAudioService()
    private lazy var mixer = AudioMixerManager(systemAudio: systemAudio, settings: settings)
    private let hotKeyManager = HotKeyManager()
    private var statusItem: NSStatusItem?
    private var cancellables: Set<AnyCancellable> = []

    private lazy var panelController = FloatingPanelController(
        mixer: mixer,
        settings: settings,
        statusButtonProvider: { [weak self] in
            self?.statusItem?.button
        }
    )

    public func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupHotKey()
        observeMuteIcon()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager.unregister()
        mixer.teardownAllTaps()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(
                systemSymbolName: systemAudio.isMasterMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                accessibilityDescription: "VolWin"
            )
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    private func setupHotKey() {
        hotKeyManager.onHotKeyPressed = { [weak self] in
            self?.panelController.toggle()
        }
        hotKeyManager.register(settings.hotKeyPreset)

        settings.onHotKeyChanged = { [weak self] preset in
            self?.hotKeyManager.register(preset)
        }
    }

    private func observeMuteIcon() {
        systemAudio.$isMasterMuted
            .receive(on: RunLoop.main)
            .sink { [weak self] muted in
                let symbol = muted ? "speaker.slash.fill" : "speaker.wave.2.fill"
                self?.statusItem?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "VolWin")
            }
            .store(in: &cancellables)
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            panelController.toggle()
            return
        }

        if event.type == .rightMouseUp {
            showContextMenu(from: sender)
        } else {
            panelController.toggle()
        }
    }

    private func showContextMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: panelController.isVisible ? "Hide VolWin" : "Open VolWin", action: #selector(togglePanel), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Reset All App Volumes", action: #selector(resetAllVolumes), keyEquivalent: "")
        menu.addItem(withTitle: "System Audio Permissions…", action: #selector(openAudioPermissions), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit VolWin", action: #selector(quitApp), keyEquivalent: "q")

        for item in menu.items where item.action != nil {
            item.target = self
        }

        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func togglePanel() {
        panelController.toggle()
    }

    @objc private func resetAllVolumes() {
        mixer.resetAllAppVolumes()
    }

    @objc private func openAudioPermissions() {
        mixer.openAudioPermissionSettings()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
