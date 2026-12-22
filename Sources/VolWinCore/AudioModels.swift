import Foundation

public struct AudioAppEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public var bundleID: String?
    public var name: String
    public var pids: [pid_t]
    public var processObjectIDs: [UInt32]
    public var volume: Float
    public var isMuted: Bool
    public var isRunningOutput: Bool
    public var peakLevel: Float

    public init(
        id: String,
        bundleID: String? = nil,
        name: String,
        pids: [pid_t] = [],
        processObjectIDs: [UInt32] = [],
        volume: Float = 1.0,
        isMuted: Bool = false,
        isRunningOutput: Bool = false,
        peakLevel: Float = 0.0
    ) {
        self.id = id
        self.bundleID = bundleID
        self.name = name
        self.pids = pids
        self.processObjectIDs = processObjectIDs
        self.volume = volume
        self.isMuted = isMuted
        self.isRunningOutput = isRunningOutput
        self.peakLevel = peakLevel
    }
}

public struct AudioOutputDevice: Identifiable, Equatable, Sendable {
    public let id: UInt32
    public let uid: String
    public let name: String
    public var isDefault: Bool
    public let isBluetooth: Bool
    public let isBuiltIn: Bool

    public init(
        id: UInt32,
        uid: String,
        name: String,
        isDefault: Bool = false,
        isBluetooth: Bool = false,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.uid = uid
        self.name = name
        self.isDefault = isDefault
        self.isBluetooth = isBluetooth
        self.isBuiltIn = isBuiltIn
    }
}

public enum VolumeCurve {
    public static let minSlider: Float = 0.0
    public static let unitySlider: Float = 1.0
    public static let maxBoostSlider: Float = 2.0

    /// Converts a UI slider position (`0.0...2.0`) to a perceptual linear audio gain.
    /// - `0.0` -> `0.0` (silence)
    /// - `0.0..<1.0` -> smooth quadratic curve so quiet adjustments feel natural
    /// - `1.0` -> `1.0` (unity gain, zero processing overhead)
    /// - `1.0...2.0` -> linear boost up to `2.0x` (pair with `softClip` in the IOProc)
    public static func sliderToGain(_ slider: Float, allowBoost: Bool = true) -> Float {
        let upper = allowBoost ? maxBoostSlider : unitySlider
        let clamped = max(minSlider, min(upper, slider))
        if clamped <= 0.0001 {
            return 0.0
        }
        if clamped <= 1.0 {
            return powf(clamped, 1.5)
        }
        return clamped
    }

    /// Soft-clips samples above `0.95` using `tanhf` so boosted audio (`> 100%`)
    /// stays finite and bounded in `[-1.0, 1.0]` without harsh digital clipping.
    @inline(__always)
    public static func softClip(_ sample: Float) -> Float {
        if !sample.isFinite {
            return 0.0
        }
        let threshold: Float = 0.95
        let absSample = abs(sample)
        if absSample <= threshold {
            return sample
        }
        let sign: Float = sample >= 0 ? 1.0 : -1.0
        let excess = absSample - threshold
        let headroom: Float = 1.0 - threshold // 0.05
        return sign * (threshold + headroom * tanhf(excess / headroom))
    }

    public static func displayPercentage(_ slider: Float, isMuted: Bool = false) -> String {
        if isMuted || slider <= 0.001 {
            return "0%"
        }
        let pct = Int((slider * 100.0).rounded())
        return "\(pct)%"
    }
}

public enum GlassStyleOption: String, CaseIterable, Identifiable, Codable, Sendable {
    case regular
    case clear

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .regular: return "Regular"
        case .clear: return "Clear"
        }
    }

    public var subtitle: String {
        switch self {
        case .regular: return "Balanced frosted Liquid Glass"
        case .clear: return "Ultra-translucent optical glass"
        }
    }
}

public enum AppearanceOption: String, CaseIterable, Identifiable, Codable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

public enum AccentTintOption: String, CaseIterable, Identifiable, Codable, Sendable {
    case neutral
    case teal
    case blue
    case indigo
    case rose
    case amber
    case emerald

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .neutral: return "Neutral"
        case .teal: return "Teal"
        case .blue: return "Blue"
        case .indigo: return "Indigo"
        case .rose: return "Rose"
        case .amber: return "Amber"
        case .emerald: return "Emerald"
        }
    }

    /// RGB components in `0...1`. Returns `nil` for `.neutral` (untinted glass).
    public var rgb: (r: Double, g: Double, b: Double)? {
        switch self {
        case .neutral: return nil
        case .teal: return (0.13, 0.65, 0.65)
        case .blue: return (0.20, 0.52, 0.96)
        case .indigo: return (0.39, 0.40, 0.95)
        case .rose: return (0.92, 0.30, 0.48)
        case .amber: return (0.93, 0.62, 0.16)
        case .emerald: return (0.14, 0.72, 0.46)
        }
    }
}

public enum HotKeyPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case cmdShiftA
    case optionA
    case ctrlShiftA
    case cmdOptionA

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cmdShiftA: return "⌘ ⇧ A"
        case .optionA: return "⌥ A"
        case .ctrlShiftA: return "⌃ ⇧ A"
        case .cmdOptionA: return "⌘ ⌥ A"
        }
    }

    /// Carbon virtual key code for ANSI 'A' (`kVK_ANSI_A == 0x00`).
    public var carbonKeyCode: UInt32 {
        0x00
    }

    /// Carbon modifier flags matching Carbon HIToolbox constants.
    public var carbonModifiers: UInt32 {
        // cmdKey = 256, shiftKey = 512, optionKey = 2048, controlKey = 4096
        switch self {
        case .cmdShiftA: return 256 | 512
        case .optionA: return 2048
        case .ctrlShiftA: return 4096 | 512
        case .cmdOptionA: return 256 | 2048
        }
    }
}

public enum AppGrouping {
    private static let helperSuffixes: [String] = [
        ".helper.renderer",
        ".helper.gpu",
        ".helper.plugin",
        ".helper.alerts",
        ".helper",
        ".renderer",
        ".gpu",
        ".xpc",
        ".service",
        ".agent",
        ".extension",
        ".audio"
    ]

    /// Normalizes helper/sub-process bundle identifiers so multi-process apps
    /// (Chromium browsers, Electron apps, Safari/WebKit) group into a single mixer row.
    public static func canonicalBundleID(for rawBundleID: String?) -> String? {
        guard let raw = rawBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }

        let lowered = raw.lowercased()

        // WebKit content/GPU helpers belong to Safari unless another host is known.
        if lowered.hasPrefix("com.apple.webkit.") {
            return "com.apple.Safari"
        }

        // Known Chromium/Electron helper patterns: strip trailing `.helper*` keeping original casing.
        var candidate = raw
        var didStrip = true
        while didStrip {
            didStrip = false
            let lowerCandidate = candidate.lowercased()
            for suffix in helperSuffixes {
                if lowerCandidate.hasSuffix(suffix) {
                    let newEnd = candidate.index(candidate.endIndex, offsetBy: -suffix.count)
                    let stripped = String(candidate[..<newEnd])
                    if stripped.contains(".") {
                        candidate = stripped
                        didStrip = true
                        break
                    }
                }
            }
            // Handle `.helper.<name>` or `.Helper (Renderer)` patterns.
            if let range = candidate.range(of: ".helper.", options: [.caseInsensitive, .backwards]) {
                let prefix = String(candidate[..<range.lowerBound])
                if prefix.contains(".") {
                    candidate = prefix
                    didStrip = true
                }
            }
        }

        return candidate
    }

    /// Stable grouping identifier for an audio process.
    public static func groupID(bundleID: String?, pid: pid_t, fallbackName: String? = nil) -> String {
        if let canonical = canonicalBundleID(for: bundleID) {
            return canonical
        }
        if let fallbackName, !fallbackName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "process:\(fallbackName.lowercased())"
        }
        return "pid:\(pid)"
    }
}
