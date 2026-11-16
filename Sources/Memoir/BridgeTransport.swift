import CoreGraphics
import Darwin
import Foundation

/// Penghubung Memoir <-> ekstensi Chrome (folder ChromeExtension).
///
///   Ekstensi --native messaging--> Memoir (mode relay, dijalankan Chrome) --socket lokal--> Memoir (aplikasi)
///
/// Chrome menjalankan biner Memoir sendiri sebagai "native messaging host". Proses itu (lihat `Relay`)
/// hanya meneruskan pesan ke aplikasi Memoir yang sedang berjalan lewat Unix socket.
enum BridgeConfig {
    static let hostName = "local.memoir.bridge"
    /// ID tetap ekstensi (ditentukan oleh "key" di ChromeExtension/manifest.json).
    static let extensionID = "neplfdlhkfgdbfpplbainciicpfecejh"

    static var supportDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Memoir", isDirectory: true)
    }

    static var socketPath: String { supportDir.appendingPathComponent("bridge.sock").path }
}

struct BrowserTab: Identifiable, Hashable {
    let id: Int
    let windowID: Int
    let index: Int
    let title: String
    let url: String
    let active: Bool
    let audible: Bool
    let favIconURL: URL?

    var host: String {
        if let host = URL(string: url)?.host, !host.isEmpty { return host }
        return url
    }
}

/// Metadata jendela browser dari ekstensi Chrome (`chrome.windows.getAll`) untuk mencocokkan
/// `BrowserTab.windowID` dengan `SCWindow` di macOS secara akurat.
struct BrowserWindow: Identifiable, Hashable {
    let id: Int
    let left: Double
    let top: Double
    let width: Double
    let height: Double
    let focused: Bool
    let incognito: Bool

    var frame: CGRect { CGRect(x: left, y: top, width: width, height: height) }
}

// MARK: - Frame native messaging: panjang UInt32 little-endian + JSON UTF-8

enum Frame {
    static func read(_ fd: Int32) -> Data? {
        guard let header = readExactly(fd, 4) else { return nil }
        let length = header.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        if length == 0 { return Data() }
        guard length <= 256 * 1024 * 1024 else { return nil }
        return readExactly(fd, Int(length))
    }

    static func write(_ fd: Int32, _ payload: Data) -> Bool {
        var length = UInt32(payload.count).littleEndian
        var out = Data(bytes: &length, count: 4)
        out.append(payload)
        return out.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(fd, base.advanced(by: sent), raw.count - sent)
                if n > 0 { sent += n }
                else if n < 0 && errno == EINTR { continue }
                else { return false }
            }
            return true
        }
    }

    static func encode(_ object: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: object)
    }

    private static func readExactly(_ fd: Int32, _ count: Int) -> Data? {
        var data = Data(count: count)
        var got = 0
        while got < count {
            let n = data.withUnsafeMutableBytes { raw -> Int in
                Darwin.read(fd, raw.baseAddress!.advanced(by: got), count - got)
            }
            if n > 0 { got += n }
            else if n < 0 && errno == EINTR { continue }
            else { return nil }
        }
        return data
    }
}

enum UnixSocket {
    static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in raw.copyBytes(from: bytes) }
        return addr
    }

    static func connect(_ path: String) -> Int32? {
        guard var addr = address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { close(fd); return nil }
        noSigPipe(fd)
        return fd
    }

    static func noSigPipe(_ fd: Int32) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }
}
