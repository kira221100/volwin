import Foundation

public struct SavedAppAudioState: Codable, Equatable, Sendable {
    public var volume: Float
    public var isMuted: Bool
    public var displayName: String?

    public init(volume: Float = 1.0, isMuted: Bool = false, displayName: String? = nil) {
        self.volume = volume
        self.isMuted = isMuted
        self.displayName = displayName
    }
}

public final class VolumePersistence {
    public static let defaultKey = "volwin.savedAppAudioStates.v1"

    private let defaults: UserDefaults
    private let key: String
    private var cache: [String: SavedAppAudioState]

    public init(defaults: UserDefaults = .standard, key: String = VolumePersistence.defaultKey) {
        self.defaults = defaults
        self.key = key
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: SavedAppAudioState].self, from: data) {
            self.cache = decoded
        } else {
            self.cache = [:]
        }
    }

    public func state(for appID: String) -> SavedAppAudioState? {
        cache[appID]
    }

    public func allStates() -> [String: SavedAppAudioState] {
        cache
    }

    public func save(volume: Float, isMuted: Bool, displayName: String? = nil, for appID: String) {
        let clampedVolume = max(VolumeCurve.minSlider, min(VolumeCurve.maxBoostSlider, volume))
        let isUnity = abs(clampedVolume - 1.0) < 0.005 && !isMuted
        if isUnity {
            cache.removeValue(forKey: appID)
        } else {
            cache[appID] = SavedAppAudioState(
                volume: clampedVolume,
                isMuted: isMuted,
                displayName: displayName
            )
        }
        persist()
    }

    public func remove(for appID: String) {
        guard cache.removeValue(forKey: appID) != nil else { return }
        persist()
    }

    public func resetAll() {
        cache.removeAll()
        defaults.removeObject(forKey: key)
    }

    private func persist() {
        if cache.isEmpty {
            defaults.removeObject(forKey: key)
            return
        }
        if let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: key)
        }
    }
}
