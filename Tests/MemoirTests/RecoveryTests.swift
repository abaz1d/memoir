import XCTest
@testable import Memoir

final class DiskGuardTests: XCTestCase {
    private let mb: Int64 = 1024 * 1024

    func testUnknownSpaceNeverBlocks() {
        XCTAssertEqual(DiskGuard.level(forAvailable: nil), .ok)
        XCTAssertTrue(DiskGuard.canStart(availableBytes: nil))
    }

    func testLevels() {
        XCTAssertEqual(DiskGuard.level(forAvailable: 100 * mb), .critical)
        XCTAssertEqual(DiskGuard.level(forAvailable: DiskGuard.stopBytes), .low)
        XCTAssertEqual(DiskGuard.level(forAvailable: 1024 * mb), .low)
        XCTAssertEqual(DiskGuard.level(forAvailable: 5 * 1024 * mb), .ok)
    }

    func testCanStartThreshold() {
        XCTAssertFalse(DiskGuard.canStart(availableBytes: 400 * mb))
        XCTAssertTrue(DiskGuard.canStart(availableBytes: 600 * mb))
    }
}

final class RecoveryTests: XCTestCase {
    private var root: URL!
    private var source: URL!
    private var dest: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("memoir-tests-\(UUID().uuidString)")
        source = root.appendingPathComponent("src")
        dest = root.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ name: String, header: [UInt8] = [], size: Int = 6_000) throws {
        var data = Data(header)
        data.append(Data(repeating: 0x42, count: max(size - header.count, 0)))
        try data.write(to: source.appendingPathComponent(name))
    }

    func testSniffExtension() {
        XCTAssertEqual(Recovery.sniffExtension(header: [0x1A, 0x45, 0xDF, 0xA3, 0, 0, 0, 0, 0, 0, 0, 0]), "webm")
        XCTAssertEqual(Recovery.sniffExtension(header: [0, 0, 0, 0x20, 0x66, 0x74, 0x79, 0x70, 0x4D, 0x34, 0x41, 0x20]), "m4a")
        XCTAssertEqual(Recovery.sniffExtension(header: [0, 0, 0, 0x14, 0x66, 0x74, 0x79, 0x70, 0x71, 0x74, 0x20, 0x20]), "mov")
        XCTAssertEqual(Recovery.sniffExtension(header: [0, 0, 0, 0x20, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D]), "mp4")
        XCTAssertEqual(Recovery.sniffExtension(header: [1, 2, 3]), "webm")
    }

    func testRecoversUsefulFilesAndDiscardsJunk() throws {
        try write("memoir-aaa.mov")
        try write("memoir-tab-123.part", header: [0x1A, 0x45, 0xDF, 0xA3])
        try write("memoir-mic-xyz.mov")
        try write("memoir-bbb.mix.m4a")
        try write("memoir-tiny.mov", size: 10)

        let recovered = Recovery.recoverInterrupted(from: source, into: dest)

        XCTAssertEqual(recovered.count, 3)
        XCTAssertTrue(recovered.allSatisfy { $0.lastPathComponent.hasPrefix("Memoir recovered") })
        XCTAssertTrue(recovered.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertEqual(recovered.filter { $0.pathExtension == "webm" }.count, 1)
        XCTAssertEqual(recovered.filter { $0.lastPathComponent.contains("(mic)") }.count, 1)
        // Folder sumber bersih: yang berguna dipindah, sisanya dibuang.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: source.path).count, 0)
    }

    func testNameCollisionsGetSuffix() throws {
        try write("memoir-one.mov")
        try write("memoir-two.mov")
        let recovered = Recovery.recoverInterrupted(from: source, into: dest)
        XCTAssertEqual(Set(recovered.map(\.lastPathComponent)).count, 2)
    }

    func testEmptySourceReturnsNothing() {
        XCTAssertTrue(Recovery.recoverInterrupted(from: source, into: dest).isEmpty)
    }
}
