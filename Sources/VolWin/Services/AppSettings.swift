import AppKit
import Combine
import Foundation
import ServiceManagement
import SwiftUI
import VolWinCore

@MainActor
public final class AppSettings: ObservableObject {
    private let defaults: UserDefaults

    private enum Keys {
        static let glassStyle = "volwin.glassStyle"
        static let appearance = "volwin.appearance"
        static let accentTint = "volwin.accentTint"
        static let hotKeyPreset = "volwin.hotKeyPreset"
        static let allowBoost = "volwin.allowBoost"
        static let rememberAppVolumes = "volwin.rememberAppVolumes"
        static let showInactiveApps = "volwin.showInactiveApps"
        static let savedPanelX = "volwin.savedPanelX"
        static let savedPanelY = "volwin.savedPanelY"
    }

    @Published public var glassStyle: GlassStyleOption {
        didSet { defaults.set(glassStyle.rawValue, forKey: Keys.glassStyle) }
    }

    @Published public var appearance: AppearanceOption {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    @Published public var accentTint: AccentTintOption {
        didSet { defaults.set(accentTint.rawValue, forKey: Keys.accentTint) }
    }

    @Published public var hotKeyPreset: HotKeyPreset {
        didSet {
            defaults.set(hotKeyPreset.rawValue, forKey: Keys.hotKeyPreset)
            onHotKeyChanged?(hotKeyPreset)
        }
    }

    @Published public var allowBoost: Bool {
        didSet { defaults.set(allowBoost, forKey: Keys.allowBoost) }
    }

    @Published public var rememberAppVolumes: Bool {
        didSet { defaults.set(rememberAppVolumes, forKey: Keys.rememberAppVolumes) }
    }

    @Published public var showInactiveApps: Bool {
        didSet { defaults.set(showInactiveApps, forKey: Keys.showInactiveApps) }
    }

    @Published public var launchAtLogin: Bool = false

    public var onHotKeyChanged: ((HotKeyPreset) -> Void)?

    public var savedPanelOrigin: NSPoint? {
        get {
            guard defaults.object(forKey: Keys.savedPanelX) != nil,
                  defaults.object(forKey: Keys.savedPanelY) != nil else {
                return nil
            }
            return NSPoint(
                x: defaults.double(forKey: Keys.savedPanelX),
                y: defaults.double(forKey: Keys.savedPanelY)
            )
        }
        set {
            if let origin = newValue {
                defaults.set(origin.x, forKey: Keys.savedPanelX)
                defaults.set(origin.y, forKey: Keys.savedPanelY)
            } else {
                defaults.removeObject(forKey: Keys.savedPanelX)
                defaults.removeObject(forKey: Keys.savedPanelY)
            }
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let raw = defaults.string(forKey: Keys.glassStyle),
           let val = GlassStyleOption(rawValue: raw) {
            self.glassStyle = val
        } else {
            self.glassStyle = .regular
        }

        if let raw = defaults.string(forKey: Keys.appearance),
           let val = AppearanceOption(rawValue: raw) {
            self.appearance = val
        } else {
            self.appearance = .system
        }

        if let raw = defaults.string(forKey: Keys.accentTint),
           let val = AccentTintOption(rawValue: raw) {
            self.accentTint = val
        } else {
            self.accentTint = .neutral
        }

        if let raw = defaults.string(forKey: Keys.hotKeyPreset),
           let val = HotKeyPreset(rawValue: raw) {
            self.hotKeyPreset = val
        } else {
            self.hotKeyPreset = .cmdShiftA
        }

        self.allowBoost = defaults.object(forKey: Keys.allowBoost) as? Bool ?? true
        self.rememberAppVolumes = defaults.object(forKey: Keys.rememberAppVolumes) as? Bool ?? true
        self.showInactiveApps = defaults.object(forKey: Keys.showInactiveApps) as? Bool ?? false
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    public var resolvedNSAppearance: NSAppearance? {
        switch appearance {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    public var swiftUIColorScheme: ColorScheme? {
        switch appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var effectiveAccentColor: Color {
        guard let rgb = accentTint.rgb else {
            return Color.accentColor
        }
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    public var effectiveGlassTintNSColor: NSColor? {
        guard let rgb = accentTint.rgb else {
            return nil
        }
        return NSColor(calibratedRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0.22)
    }

    public var effectiveGlassTintColor: Color? {
        guard let rgb = accentTint.rgb else {
            return nil
        }
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b).opacity(0.28)
    }
}
