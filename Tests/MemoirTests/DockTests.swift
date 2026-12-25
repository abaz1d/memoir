import XCTest
@testable import Memoir

final class DockTests: XCTestCase {
    func testMostAdvancedPrefersRunningAndIgnoresFailed() {
        XCTAssertNil(TranscriptJob.mostAdvanced(in: []))
        XCTAssertNil(TranscriptJob.mostAdvanced(in: [.failed("x")]))
        XCTAssertEqual(TranscriptJob.mostAdvanced(in: [.queued, .failed("x")]), .queued)
        XCTAssertEqual(TranscriptJob.mostAdvanced(in: [.downloading(1), .running(0.1), .running(0.4), .preparing]),
                       .running(0.4))
    }

    func testPanelStaysOpenWhenItShrinksUnderCursor() {
        let tall = CGRect(x: 0, y: 0, width: 600, height: 600)
        let short = CGRect(x: 50, y: 300, width: 500, height: 300)
        let onDock = CGPoint(x: 300, y: 20)
        var region = HoverRegion()
        XCTAssertTrue(region.contains(onDock, in: tall))
        // Panel memendek, kursor diam: tetap dianggap di dalam, berapa kali pun dicek.
        XCTAssertTrue(region.contains(onDock, in: short))
        XCTAssertTrue(region.contains(onDock, in: short))
        // Keluar dari area lama: baru dianggap keluar, dan area lama tidak berlaku lagi.
        XCTAssertFalse(region.contains(CGPoint(x: 300, y: -50), in: short))
        XCTAssertFalse(region.contains(onDock, in: short))
    }

    func testOldAreaExpiresOnceCursorEntersNewPanel() {
        let tall = CGRect(x: 0, y: 0, width: 600, height: 600)
        let short = CGRect(x: 0, y: 300, width: 600, height: 300)
        var region = HoverRegion()
        _ = region.contains(CGPoint(x: 300, y: 20), in: tall)
        XCTAssertTrue(region.contains(CGPoint(x: 300, y: 20), in: short))
        XCTAssertTrue(region.contains(CGPoint(x: 300, y: 400), in: short))
        XCTAssertFalse(region.contains(CGPoint(x: 300, y: 20), in: short))
    }

    func testFarMouseMovesAreIgnoredWhileCollapsed() {
        let top = CGPoint(x: 756, y: 982)
        XCTAssertTrue(NotchHitArea.isNearCollapsed(CGPoint(x: 756, y: 981), top: top))
        // Bentuk tertutup terlebar (pesan yang turun dari notch) harus tetap tercakup.
        XCTAssertTrue(NotchHitArea.isNearCollapsed(CGPoint(x: 756 + 210, y: 982 - 82), top: top))
        XCTAssertFalse(NotchHitArea.isNearCollapsed(CGPoint(x: 756, y: 500), top: top))
        XCTAssertFalse(NotchHitArea.isNearCollapsed(CGPoint(x: 100, y: 981), top: top))
    }

    func testPercentIsClamped() {
        XCTAssertEqual(TranscriptJob.running(0.42).percent, 42)
        XCTAssertEqual(TranscriptJob.downloading(1.5).percent, 100)
        XCTAssertNil(TranscriptJob.queued.percent)
    }

    func testDockOrderMatchesShortcuts() {
        // ⌘1 = Beranda … ⌘6 = Pengaturan (tidak tampil di dock).
        XCTAssertEqual(DockTab.allCases.map(\.rawValue), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(DockTab(rawValue: 0), .home)
        XCTAssertEqual(DockTab(rawValue: 5), .settings)
        XCTAssertFalse(DockTab.docked.contains(.settings))
    }
}

final class LevelTapeTests: XCTestCase {
    func testKeepsPeakPerBucketAndLane() {
        let tape = LevelTape()
        tape.push(0.3, lane: .meeting, at: 1.0)
        tape.push(0.7, lane: .meeting, at: 1.01)
        tape.push(0.5, lane: .meeting, at: 1.02)
        tape.push(0.2, lane: .mic, at: 1.02)
        let index = LevelTape.index(at: 1.0)
        XCTAssertEqual(tape.level(.meeting, at: index), 0.7)
        XCTAssertEqual(tape.level(.mic, at: index), 0.2)
        XCTAssertEqual(tape.latest, index)
    }

    func testOldBucketsAreForgotten() {
        let tape = LevelTape()
        tape.push(0.9, lane: .mic, at: 0)
        let later = Double(LevelTape.capacity) * LevelTape.step + LevelTape.step / 2
        tape.push(0.1, lane: .mic, at: later)
        XCTAssertEqual(tape.level(.mic, at: 0), 0)
        // Level terlambat dari ember yang sudah tertimpa diabaikan.
        tape.push(1, lane: .mic, at: 0)
        XCTAssertEqual(tape.level(.mic, at: LevelTape.index(at: later)), 0.1)
    }

    func testAdvanceOnlyMovesForwardAndResetClears() {
        let tape = LevelTape()
        tape.push(0.5, lane: .mic, at: 3)
        tape.advance(to: 1)
        XCTAssertEqual(tape.latest, LevelTape.index(at: 3))
        tape.advance(to: 6)
        XCTAssertEqual(tape.latest, LevelTape.index(at: 6))
        XCTAssertEqual(tape.level(.mic, at: tape.latest), 0)
        tape.reset()
        XCTAssertEqual(tape.latest, 0)
        XCTAssertEqual(tape.level(.mic, at: LevelTape.index(at: 3)), 0)
    }
}

final class WaveformTests: XCTestCase {
    func testBinnerKeepsLoudestPerBinAndNormalizes() {
        var binner = PeakBinner(count: 4, duration: 8)
        binner.add(0.1, at: 0)
        binner.add(0.2, at: 1.9)
        binner.add(0.4, at: 7.9)
        binner.add(0.3, at: 99)   // lewat durasi: masuk batang terakhir
        XCTAssertEqual(binner.bins, [0.2, 0, 0, 0.4])
        XCTAssertEqual(binner.normalized.last ?? 0, 1, accuracy: 0.0001)
        XCTAssertEqual(PeakBinner(count: 2, duration: 1).normalized, [0, 0])
    }

    func testResampleUpAndDown() {
        XCTAssertEqual(PeakBinner.resample([0.1, 0.9, 0.2, 0.3], to: 2), [0.9, 0.3])
        XCTAssertEqual(PeakBinner.resample([0.5], to: 3), [0.5, 0.5, 0.5])
        XCTAssertEqual(PeakBinner.resample([], to: 3), [])
    }

    func testTitleWithoutTimestamp() {
        XCTAssertEqual(RecordingFile.stripStamp("2026-12-24 09.30.11 · Sprint review"), "Sprint review")
        XCTAssertEqual(RecordingFile.stripStamp("2026-12-24 09.30.11 · A · B (audio)"), "A · B (audio)")
        XCTAssertEqual(RecordingFile.stripStamp("2026-12-24 09.30.11"), "2026-12-24 09.30.11")
        XCTAssertEqual(RecordingFile.stripStamp("Rapat · Senin"), "Rapat · Senin")
    }
}

final class MotionTests: XCTestCase {
    func testWaveMotionStartsAndSettles() {
        XCTAssertEqual(WaveMotion.smooth(at: 3.4) { _ in 0.5 }, 0.5, accuracy: 0.0001)
        XCTAssertEqual(WaveMotion.taper(0, width: 100, left: 10, right: 10), 0)
        XCTAssertEqual(WaveMotion.taper(50, width: 100, left: 10, right: 10), 1)
        XCTAssertEqual(WaveMotion.slide(now: 10.06, latestAt: 10, step: 0.12), 0.5, accuracy: 0.001)
        XCTAssertEqual(WaveMotion.slide(now: 99, latestAt: 10, step: 0.12), 1)
        XCTAssertEqual(WaveMotion.reveal(0, at: 0), 0)
        XCTAssertEqual(WaveMotion.reveal(1, at: 1), 1)
    }

    func testKeycaps() {
        XCTAssertEqual(HotKeys.keycaps("⌃⌥Space"), ["⌃", "⌥", "Space"])
        XCTAssertEqual(HotKeys.keycaps("⌘⇧M"), ["⌘", "⇧", "M"])
    }
}

final class TipAndBubbleTests: XCTestCase {
    func testTipSplitsShortcut() {
        let tip = TipContent("Online\nRekam layar (⌘2)")
        XCTAssertEqual(tip.title, "Online")
        XCTAssertEqual(tip.detail, "Rekam layar")
        XCTAssertEqual(tip.keys, ["⌘", "2"])
        let plain = TipContent("Kursor (klik tembus)")
        XCTAssertEqual(plain.title, "Kursor (klik tembus)")
        XCTAssertEqual(plain.keys, [])
    }

    func testBubbleEdge() {
        XCTAssertFalse(BubbleShape.circle.isEdge(CGPoint(x: 100, y: 100), side: 200))
        XCTAssertTrue(BubbleShape.circle.isEdge(CGPoint(x: 192, y: 100), side: 200))
        XCTAssertFalse(BubbleShape.rounded.isEdge(CGPoint(x: 160, y: 160), side: 200))
        XCTAssertTrue(BubbleShape.circle.isEdge(CGPoint(x: 165, y: 165), side: 200))
        XCTAssertTrue(BubbleShape.rounded.isEdge(CGPoint(x: 20, y: 5), side: 200))
    }
}

final class NotchHitAreaTests: XCTestCase {
    private let top = CGPoint(x: 900, y: 1169)

    private func hit(_ x: CGFloat, _ depth: CGFloat, panel: CGSize = CGSize(width: 384, height: 160), dock: CGFloat = 0) -> Bool {
        NotchHitArea.contains(CGPoint(x: x, y: top.y - depth), top: top, panel: panel, dock: dock)
    }

    func testOnlyVisiblePartsTakeClicks() {
        XCTAssertTrue(hit(900, 80))
        // Tombol Record di popup ekstensi Chrome: di dalam jendela 860x860, tapi di luar bentuk panelnya.
        XCTAssertFalse(hit(1312, 339))
        XCTAssertFalse(hit(1110, 100))
        XCTAssertFalse(hit(900, 300))
    }

    func testDockTakesClicksButNotBesideIt() {
        let panel = CGSize(width: 760, height: 280)
        XCTAssertTrue(hit(900, 310, panel: panel, dock: 50))
        XCTAssertFalse(hit(1200, 310, panel: panel, dock: 50))
        XCTAssertFalse(hit(900, 340, panel: panel, dock: 50))
    }
}

final class NoticeTests: XCTestCase {
    func testSavedMessageKeepsItsFile() {
        // Nama rekamannya mengandung kata "tidak": tetap bukan peringatan.
        let file = URL(fileURLWithPath: "/tmp/Memoir 2026-12-25 14.32.15 · Rapat tidak penting.mp4")
        let message = L10n.savedSingleMessage(file.lastPathComponent)
        XCTAssertEqual(Notice(message: message, files: [file]), .saved([file], note: nil))
        XCTAssertEqual(Notice(message: message + " Catatan.", files: [file]), .saved([file], note: "Catatan."))
        XCTAssertEqual(Notice.title(of: [file]), "Rapat tidak penting")
    }

    func testOtherMessagesAreSorted() {
        XCTAssertEqual(Notice(message: "Gagal menyimpan", files: []), .warning("Gagal menyimpan"))
        XCTAssertEqual(Notice(message: "Transkrip disalin", files: []), .info("Transkrip disalin"))
        XCTAssertNil(Notice.warning("x").lifetime)
    }
}
