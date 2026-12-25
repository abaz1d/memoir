import XCTest
@testable import Memoir

final class BrowserStatusTests: XCTestCase {
    func testMergesProfilesOfTheSameBrowser() {
        let merged = BrowserLink.merge([
            BrowserLink(bundleID: "chrome", profiles: 1, tabs: 3, version: "0.10.0"),
            BrowserLink(bundleID: "brave", profiles: 1, tabs: 1, version: nil),
            BrowserLink(bundleID: "chrome", profiles: 1, tabs: 4, version: "0.9.0"),
        ])
        XCTAssertEqual(merged, [
            BrowserLink(bundleID: "brave", profiles: 1, tabs: 1, version: nil),
            BrowserLink(bundleID: "chrome", profiles: 2, tabs: 7, version: "0.9.0"),
        ])
    }

    func testState() {
        let link = BrowserLink(bundleID: "chrome", profiles: 1, tabs: 5, version: "0.5.0")
        XCTAssertEqual(BrowserState.of(link, running: true, latest: "0.5.0"), .connected(tabs: 5, profiles: 1))
        XCTAssertEqual(BrowserState.of(link, running: true, latest: "0.10.0"), .outdated(installed: "0.5.0", latest: "0.10.0"))
        XCTAssertEqual(BrowserState.of(link, running: true, latest: nil), .connected(tabs: 5, profiles: 1))
        XCTAssertEqual(BrowserState.of(nil, running: true, latest: "0.5.0"), .notConnected)
        XCTAssertEqual(BrowserState.of(nil, running: false, latest: "0.5.0"), .closed)
    }
}
