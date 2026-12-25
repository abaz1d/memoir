import XCTest
@testable import Memoir

final class BeaconTests: XCTestCase {
    private let width = 800, height = 200

    private func canvas() -> [UInt8] { [UInt8](repeating: 240, count: width * height * 4) }

    private func disc(_ pixels: inout [UInt8], x: Int, y: Int, radius: Int, color: (UInt8, UInt8, UInt8)) {
        for py in (y - radius)...(y + radius) {
            for px in (x - radius)...(x + radius) where (px - x) * (px - x) + (py - y) * (py - y) <= radius * radius {
                let i = (py * width + px) * 4
                (pixels[i], pixels[i + 1], pixels[i + 2]) = color
            }
        }
    }

    func testFindsBeaconAtRetinaScale() throws {
        var pixels = canvas()
        disc(&pixels, x: 700, y: 120, radius: 16, color: (255, 45, 125))
        disc(&pixels, x: 700, y: 120, radius: 5, color: (255, 255, 255))
        let found = try XCTUnwrap(Beacon.find(in: pixels, width: width, height: height, scale: 2))
        XCTAssertEqual(found.midX, 700, accuracy: 1)
        XCTAssertEqual(found.midY, 120, accuracy: 1)
    }

    func testIgnoresPinkFaviconWithoutDotAndLargeShapes() {
        var pixels = canvas()
        disc(&pixels, x: 200, y: 40, radius: 16, color: (255, 45, 125))
        disc(&pixels, x: 500, y: 100, radius: 60, color: (255, 45, 125))
        disc(&pixels, x: 500, y: 100, radius: 20, color: (255, 255, 255))
        XCTAssertNil(Beacon.find(in: pixels, width: width, height: height, scale: 2))
    }
}

final class GuideStepTests: XCTestCase {
    func testPinnedIcon() {
        XCTAssertEqual(GuideStep.current(.init(iconFound: true)), .icon)
        XCTAssertNil(GuideStep.current(.init()), "masih mencari: jangan tampilkan apa pun")
    }

    func testUnpinnedGoesToPuzzleThenMenuRow() {
        XCTAssertEqual(GuideStep.current(.init(isOnToolbar: false, topHeight: 87)), .puzzle)
        XCTAssertEqual(GuideStep.current(.init(menuRowFound: true, isOnToolbar: false, topHeight: 87)), .menuRow)
        // Baru di-pin selagi panduan tampil.
        XCTAssertEqual(GuideStep.current(.init(iconFound: true, isOnToolbar: false, topHeight: 87)), .icon)
    }

    func testPinnedButHiddenInNarrowWindow() {
        XCTAssertEqual(GuideStep.current(.init(searched: true, topHeight: 87)), .puzzle)
    }

    func testFallbacks() {
        XCTAssertEqual(GuideStep.current(.init(topHeight: 0)), .hiddenToolbar)
        XCTAssertEqual(GuideStep.current(.init(canSearch: false)), .words)
        XCTAssertEqual(GuideStep.current(.init(searched: true, puzzleKnown: false)), .words)
    }

    func testPuzzleAreaFollowsToolbar() {
        XCTAssertEqual(GuideStep.puzzleArea(windowWidth: 1200, topHeight: 87).midY, 64)
        XCTAssertEqual(GuideStep.puzzleArea(windowWidth: 1200, topHeight: 46).midY, 23)
    }
}
