import XCTest
@testable import VolWinCore

final class VolWinCoreTests: XCTestCase {
    func testVolumeCurveBoundaries() {
        XCTAssertEqual(VolumeCurve.sliderToGain(0.0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(VolumeCurve.sliderToGain(1.0), 1.0, accuracy: 0.0001)
        XCTAssertEqual(VolumeCurve.sliderToGain(2.0, allowBoost: true), 2.0, accuracy: 0.0001)
        XCTAssertEqual(VolumeCurve.sliderToGain(2.0, allowBoost: false), 1.0, accuracy: 0.0001)
        XCTAssertEqual(VolumeCurve.sliderToGain(-0.5), 0.0, accuracy: 0.0001)

        // Perceptual curve sits below linear between 0 and 1.
        let midGain = VolumeCurve.sliderToGain(0.5)
        XCTAssertGreaterThan(midGain, 0.0)
        XCTAssertLessThan(midGain, 0.5)
    }

    func testSoftClipBoundsAndFiniteness() {
        XCTAssertEqual(VolumeCurve.softClip(0.5), 0.5, accuracy: 0.0001)
        XCTAssertEqual(VolumeCurve.softClip(-0.5), -0.5, accuracy: 0.0001)

        let loud = VolumeCurve.softClip(4.0)
        XCTAssertTrue(loud.isFinite)
        XCTAssertLessThanOrEqual(loud, 1.0)
        XCTAssertGreaterThan(loud, 0.95)

        let loudNeg = VolumeCurve.softClip(-4.0)
        XCTAssertTrue(loudNeg.isFinite)
        XCTAssertGreaterThanOrEqual(loudNeg, -1.0)
        XCTAssertLessThan(loudNeg, -0.95)

        XCTAssertEqual(VolumeCurve.softClip(.nan), 0.0)
        XCTAssertEqual(VolumeCurve.softClip(.infinity), 0.0)
    }

    func testDisplayPercentage() {
        XCTAssertEqual(VolumeCurve.displayPercentage(0.0), "0%")
        XCTAssertEqual(VolumeCurve.displayPercentage(0.75), "75%")
        XCTAssertEqual(VolumeCurve.displayPercentage(1.0), "100%")
        XCTAssertEqual(VolumeCurve.displayPercentage(1.5), "150%")
        XCTAssertEqual(VolumeCurve.displayPercentage(0.8, isMuted: true), "0%")
    }

    func testAppGroupingNormalizesHelpers() {
        XCTAssertEqual(
            AppGrouping.canonicalBundleID(for: "com.google.Chrome.helper.renderer"),
            "com.google.Chrome"
        )
        XCTAssertEqual(
            AppGrouping.canonicalBundleID(for: "com.google.Chrome.helper"),
            "com.google.Chrome"
        )
        XCTAssertEqual(
            AppGrouping.canonicalBundleID(for: "com.apple.WebKit.GPU"),
            "com.apple.Safari"
        )
        XCTAssertEqual(
            AppGrouping.canonicalBundleID(for: "com.spotify.client.helper.gpu"),
            "com.spotify.client"
        )
        XCTAssertEqual(
            AppGrouping.canonicalBundleID(for: "com.tinyspeck.slackmacgap.Helper.Plugin"),
            "com.tinyspeck.slackmacgap"
        )
        XCTAssertEqual(
            AppGrouping.groupID(bundleID: nil, pid: 42, fallbackName: "ffmpeg"),
            "process:ffmpeg"
        )
        XCTAssertEqual(
            AppGrouping.groupID(bundleID: nil, pid: 99, fallbackName: nil),
            "pid:99"
        )
    }

    func testVolumePersistenceSaveLoadReset() {
        let suiteName = "VolWinTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create test UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = VolumePersistence(defaults: defaults, key: "test.states")
        store.save(volume: 0.45, isMuted: false, displayName: "Spotify", for: "com.spotify.client")
        store.save(volume: 1.0, isMuted: true, displayName: "Chrome", for: "com.google.Chrome")

        // Unity + unmuted should not persist.
        store.save(volume: 1.0, isMuted: false, displayName: "Safari", for: "com.apple.Safari")

        let reloaded = VolumePersistence(defaults: defaults, key: "test.states")
        XCTAssertEqual(reloaded.state(for: "com.spotify.client")?.volume ?? 0, 0.45, accuracy: 0.001)
        XCTAssertEqual(reloaded.state(for: "com.spotify.client")?.isMuted, false)
        XCTAssertEqual(reloaded.state(for: "com.google.Chrome")?.isMuted, true)
        XCTAssertNil(reloaded.state(for: "com.apple.Safari"))

        reloaded.remove(for: "com.spotify.client")
        XCTAssertNil(reloaded.state(for: "com.spotify.client"))

        reloaded.resetAll()
        XCTAssertTrue(reloaded.allStates().isEmpty)
    }
}
