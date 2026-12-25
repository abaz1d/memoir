import AppKit
import XCTest
@testable import Memoir

final class CameraOverlayLayoutTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

    func testFullScreenKeepsExactPosition() {
        // Layar penuh direkam 2x (retina): posisi & ukuran bubble ikut dikali 2.
        let bubble = CGRect(x: 20, y: 760, width: 200, height: 200)
        let video = CGSize(width: 3024, height: 1964)
        let rect = CameraOverlayLayout.rect(bubble: bubble, screen: screen, source: screen, videoSize: video)
        XCTAssertEqual(rect, CGRect(x: 40, y: 1520, width: 400, height: 400))
    }

    func testBubbleOverRecordedWindowIsRelativeToWindow() {
        let window = CGRect(x: 300, y: 100, width: 1000, height: 700)
        let bubble = CGRect(x: 1000, y: 500, width: 200, height: 200)
        let video = CGSize(width: 2000, height: 1400)
        let rect = CameraOverlayLayout.rect(bubble: bubble, screen: screen, source: window, videoSize: video)
        XCTAssertEqual(rect, CGRect(x: 1400, y: 800, width: 400, height: 400))
    }

    func testBubbleOutsideWindowFollowsScreenCorner() {
        // Merekam satu jendela, bubble di kanan-bawah layar (di luar jendela) -> tetap kanan-bawah video.
        let window = CGRect(x: 100, y: 100, width: 800, height: 600)
        let bubble = CGRect(x: 1292, y: 762, width: 200, height: 200)
        let video = CGSize(width: 1600, height: 1200)
        let rect = CameraOverlayLayout.rect(bubble: bubble, screen: screen, source: window, videoSize: video)!
        XCTAssertEqual(rect.maxX, 1600, accuracy: 0.5)
        XCTAssertEqual(rect.maxY, 1200, accuracy: 0.5)
        XCTAssertEqual(rect.width, rect.height)
    }

    func testBubbleNeverCoversMostOfSmallVideo() {
        let window = CGRect(x: 0, y: 0, width: 400, height: 300)
        let bubble = CGRect(x: 100, y: 50, width: 280, height: 280)
        let video = CGSize(width: 800, height: 600)
        let rect = CameraOverlayLayout.rect(bubble: bubble, screen: screen, source: window, videoSize: video)!
        XCTAssertLessThanOrEqual(rect.width, 600 * 0.45 + 0.01)
        XCTAssertGreaterThanOrEqual(rect.minX, 0)
        XCTAssertLessThanOrEqual(rect.maxY, 600)
    }

    func testInvalidInputReturnsNil() {
        XCTAssertNil(CameraOverlayLayout.rect(bubble: .zero, screen: screen, source: screen,
                                              videoSize: CGSize(width: 100, height: 100)))
        XCTAssertNil(CameraOverlayLayout.rect(bubble: CGRect(x: 0, y: 0, width: 10, height: 10),
                                              screen: screen, source: .zero,
                                              videoSize: CGSize(width: 100, height: 100)))
    }
}

final class CueCardReaderTests: XCTestCase {
    func testReadsPlainTextAndRTF() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let txt = dir.appendingPathComponent("catatan.txt")
        try "Poin 1: perkenalan\nPoin 2: demo".write(to: txt, atomically: true, encoding: .utf8)
        XCTAssertEqual(try CueCardController.readText(from: txt), "Poin 1: perkenalan\nPoin 2: demo")

        let rtf = dir.appendingPathComponent("catatan.rtf")
        let attributed = NSAttributedString(string: "Halo tim")
        let data = try attributed.data(from: NSRange(location: 0, length: attributed.length),
                                       documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        try data.write(to: rtf)
        XCTAssertEqual(try CueCardController.readText(from: rtf).trimmingCharacters(in: .whitespacesAndNewlines),
                       "Halo tim")
    }
}
