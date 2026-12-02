import XCTest
@testable import Memoir

final class MixTests: XCTestCase {
    func testMicStemURLForVideo() {
        let url = URL(fileURLWithPath: "/tmp/Rec/Memoir 2026-12-02 14.30.00 · Weekly.mp4")
        XCTAssertEqual(PostProcessor.micStemURL(for: url).path, "/tmp/Rec/Memoir 2026-12-02 14.30.00 · Weekly (mic).m4a")
    }

    func testMicStemURLDropsAudioSuffix() {
        let url = URL(fileURLWithPath: "/tmp/Rec/Memoir 2026-12-02 14.30.00 (audio).m4a")
        XCTAssertEqual(PostProcessor.micStemURL(for: url).path, "/tmp/Rec/Memoir 2026-12-02 14.30.00 (mic).m4a")
    }

    func testMicMixGainTitles() {
        XCTAssertEqual(MicMixGain.allCases.map(\.title), ["50%", "100%", "150%", "200%"])
        XCTAssertEqual(MicMixGain.normal.rawValue, 1.0)
    }

    func testMixSettingsGainDefaultsAndFallback() {
        let defaults = UserDefaults.standard
        let old = defaults.object(forKey: MixSettings.micGainKey)
        defer { defaults.set(old, forKey: MixSettings.micGainKey) }

        defaults.removeObject(forKey: MixSettings.micGainKey)
        XCTAssertEqual(MixSettings.micGain, 1.0)

        defaults.set(1.5, forKey: MixSettings.micGainKey)
        XCTAssertEqual(MixSettings.micGain, 1.5)

        // Nilai tak dikenal jatuh ke 100%, bukan menghasilkan penguatan aneh.
        defaults.set(7.0, forKey: MixSettings.micGainKey)
        XCTAssertEqual(MixSettings.micGain, 1.0)
    }
}
