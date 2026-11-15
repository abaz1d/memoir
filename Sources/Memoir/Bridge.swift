import AppKit
import Darwin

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

    /// Folder data browser berbasis Chromium (relatif ke ~/Library/Application Support).
    static let browserDirs = [
        "Google/Chrome", "Google/Chrome Beta", "Google/Chrome Dev", "Google/Chrome Canary",
        "Chromium", "Microsoft Edge", "BraveSoftware/Brave-Browser", "Vivaldi", "Arc/User Data",
    ]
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

// MARK: - Sisi aplikasi

/// Menerima sambungan dari relay, menyimpan daftar tab per browser, dan menulis rekaman tab ke file.
/// Callback dipanggil dari thread latar; penerima harus pindah sendiri ke main actor.
final class Bridge: @unchecked Sendable {
    struct Status {
        let requestID: String
        let state: String          // confirm | recording | cancelled | error
        let message: String?
        let needsIconClick: Bool
    }

    /// bundleID browser, daftar tab (nil = browser terputus).
    var onTabs: ((String, [BrowserTab]?) -> Void)?
    var onStatus: ((Status) -> Void)?
    /// requestID, file rekaman (nil bila kosong), ekstensi file, pesan error.
    var onFinished: ((String, URL?, String, String?) -> Void)?
    /// requestID, gambar JPEG kecil dari tab yang sedang direkam (untuk PiP).
    var onPreview: ((String, Data) -> Void)?
    /// requestID, level suara tab 0...1 (untuk gelombang di notch).
    var onLevel: ((String, Float) -> Void)?

    private final class Connection {
        let fd: Int32
        var bundleID = ""
        /// Tab dari profil Chrome yang memakai sambungan ini (tiap profil = satu sambungan).
        var tabs: [BrowserTab] = []
        let writeLock = NSLock()
        init(fd: Int32) { self.fd = fd }
    }

    private final class Capture {
        let requestID: String
        let bundleID: String
        let fileURL: URL
        let fd: Int32
        var handle: FileHandle?
        var nextSeq = 0
        var pending: [Int: Data] = [:]
        var bytes = 0
        var ext = "webm"
        init(requestID: String, bundleID: String, fileURL: URL, fd: Int32, handle: FileHandle?) {
            self.requestID = requestID
            self.bundleID = bundleID
            self.fileURL = fileURL
            self.fd = fd
            self.handle = handle
        }
    }

    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var connections: [Int32: Connection] = [:]
    private var capture: Capture?

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    // MARK: Start

    /// Browser tempat Memoir terdaftar sebagai native host (untuk diagnosis di notch).
    private(set) var registeredIn: [String] = []
    /// Lokasi program penghubung yang dipakai Chrome.
    private(set) var hostPath = ""
    var isListening: Bool { listenFD >= 0 }

    /// Browser yang sedang tersambung: bundle ID + jumlah tab.
    var connectionSummary: [(bundleID: String, tabs: Int)] {
        locked {
            connections.values.map { (bundleID: $0.bundleID.isEmpty ? "(belum dikenal)" : $0.bundleID, tabs: $0.tabs.count) }
        }
    }

    func start() {
        signal(SIGPIPE, SIG_IGN)
        (registeredIn, hostPath) = Self.installHostManifests()
        startListening()
    }

    /// Daftar ulang ke browser dan buka ulang socket bila hilang. Dipanggil dari tombol "Hubungkan".
    /// false = socket gagal dibuka.
    @discardableResult
    func restart() -> Bool {
        (registeredIn, hostPath) = Self.installHostManifests()
        if listenFD >= 0, FileManager.default.fileExists(atPath: BridgeConfig.socketPath) { return true }
        if listenFD >= 0 { close(listenFD); listenFD = -1 } // thread accept lama ikut berhenti
        return startListening()
    }

    @discardableResult
    private func startListening() -> Bool {
        guard openListener() else {
            NSLog("[Memoir] Bridge: gagal membuka socket di \(BridgeConfig.socketPath)")
            return false
        }
        let fd = listenFD
        Thread.detachNewThread { [weak self] in
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 {
                    if errno == EINTR { continue }
                    break
                }
                UnixSocket.noSigPipe(client)
                guard let self else { close(client); break }
                let conn = Connection(fd: client)
                self.locked { self.connections[client] = conn }
                Thread.detachNewThread { [weak self] in self?.readLoop(conn) }
            }
        }
        return true
    }

    private func openListener() -> Bool {
        let path = BridgeConfig.socketPath
        try? FileManager.default.createDirectory(at: BridgeConfig.supportDir, withIntermediateDirectories: true)
        unlink(path)
        guard var addr = UnixSocket.address(path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, Darwin.listen(fd, 8) == 0 else { close(fd); return false }
        chmod(path, 0o600)
        listenFD = fd
        return true
    }

    /// Daftarkan Memoir sebagai native messaging host di setiap browser Chromium yang terpasang.
    /// Mengembalikan folder browser yang berhasil ditulisi + lokasi program penghubung.
    @discardableResult
    static func installHostManifests() -> ([String], String) {
        guard let exe = Bundle.main.executableURL else { return ([], "") }
        let fm = FileManager.default

        // Salin biner ke ~/Library/Application Support/Memoir supaya Chrome tidak perlu akses ke
        // folder Documents (tempat build/Memoir.app) dan relay tetap ada saat app di-build ulang.
        // Hapus dulu lalu salin: proses relay yang sedang jalan tetap memakai file lamanya.
        try? fm.createDirectory(at: BridgeConfig.supportDir, withIntermediateDirectories: true)
        let relay = BridgeConfig.supportDir.appendingPathComponent("memoir-bridge")
        try? fm.removeItem(at: relay)
        var hostPath = exe.path
        if (try? fm.copyItem(at: exe, to: relay)) != nil {
            // Salinan di luar .app perlu ditandatangani ulang (ad-hoc) supaya macOS mau menjalankannya.
            // /usr/bin/codesign hanya ada bila Command Line Tools terpasang; kalau tidak ada atau gagal,
            // pakai biner asli di dalam Memoir.app saja.
            let sign = Process()
            sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            sign.arguments = ["--force", "--sign", "-", relay.path]
            sign.standardOutput = FileHandle.nullDevice
            sign.standardError = FileHandle.nullDevice
            var signed = false
            if fm.isExecutableFile(atPath: "/usr/bin/codesign"), (try? sign.run()) != nil {
                sign.waitUntilExit()
                signed = sign.terminationStatus == 0
            }
            if signed {
                hostPath = relay.path
            } else {
                try? fm.removeItem(at: relay)
            }
        }

        let manifest: [String: Any] = [
            "name": BridgeConfig.hostName,
            "description": "Memoir bridge",
            "path": hostPath,
            "type": "stdio",
            "allowed_origins": ["chrome-extension://\(BridgeConfig.extensionID)/"],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: manifest,
                                                      options: [.prettyPrinted, .withoutEscapingSlashes])
        else { return ([], hostPath) }
        let support = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        var written: [String] = []
        for dir in BridgeConfig.browserDirs {
            let browser = support.appendingPathComponent(dir)
            guard fm.fileExists(atPath: browser.path) else { continue }
            let hosts = browser.appendingPathComponent("NativeMessagingHosts", isDirectory: true)
            try? fm.createDirectory(at: hosts, withIntermediateDirectories: true)
            if (try? data.write(to: hosts.appendingPathComponent("\(BridgeConfig.hostName).json"), options: .atomic)) != nil {
                written.append(dir)
            }
        }
        return (written, hostPath)
    }

    // MARK: Baca pesan

    private func readLoop(_ conn: Connection) {
        while let data = Frame.read(conn.fd) {
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = object["type"] as? String else { continue }
            handle(type, object, conn)
        }
        close(conn.fd)

        let (bundle, remaining, lostCapture) = locked { () -> (String, [BrowserTab]?, String?) in
            connections[conn.fd] = nil
            let lost = capture?.fd == conn.fd ? capture?.requestID : nil
            return (conn.bundleID, mergedTabs(conn.bundleID), lost)
        }
        if let lostCapture { finishCapture(requestID: lostCapture, error: "Sambungan ke browser terputus.") }
        if !bundle.isEmpty { onTabs?(bundle, remaining) }
    }

    private func handle(_ type: String, _ msg: [String: Any], _ conn: Connection) {
        switch type {
        case "relay":
            // Pesan pertama dari relay: browser mana yang menjalankannya.
            let bundle = (msg["bundleId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "unknown.browser"
            locked { conn.bundleID = bundle }
            send(conn, ["type": "getTabs"])

        case "tabs":
            let list = (msg["tabs"] as? [[String: Any]] ?? []).compactMap { t -> BrowserTab? in
                guard let id = t["id"] as? Int else { return nil }
                return BrowserTab(id: id,
                                  windowID: t["windowId"] as? Int ?? 0,
                                  index: t["index"] as? Int ?? 0,
                                  title: t["title"] as? String ?? "Tab",
                                  url: t["url"] as? String ?? "",
                                  active: t["active"] as? Bool ?? false,
                                  audible: t["audible"] as? Bool ?? false,
                                  favIconURL: (t["favIconUrl"] as? String).flatMap { URL(string: $0) })
            }
            // Gabungkan dengan tab dari profil lain di browser yang sama.
            let (bundle, merged) = locked { () -> (String, [BrowserTab]?) in
                conn.tabs = list
                return (conn.bundleID, mergedTabs(conn.bundleID))
            }
            if !bundle.isEmpty { onTabs?(bundle, merged ?? []) }

        case "status":
            guard let requestID = msg["requestId"] as? String, let state = msg["state"] as? String else { return }
            if state == "recording", let mime = msg["mime"] as? String {
                locked {
                    if capture?.requestID == requestID {
                        capture?.ext = mime.hasPrefix("video/mp4") ? "mp4"
                            : mime.hasPrefix("audio/mp4") ? "m4a" : "webm"
                    }
                }
            }
            if state == "cancelled" || state == "error" { discardCapture(requestID: requestID) }
            onStatus?(Status(requestID: requestID, state: state,
                             message: msg["message"] as? String,
                             needsIconClick: msg["needsIconClick"] as? Bool ?? false))

        case "chunk":
            guard let requestID = msg["requestId"] as? String,
                  let seq = msg["seq"] as? Int,
                  let b64 = msg["data"] as? String,
                  let bytes = Data(base64Encoded: b64) else { return }
            locked {
                guard let c = capture, c.requestID == requestID else { return }
                c.pending[seq] = bytes
                // Potongan yang tertunda lebih dari 5 detik dianggap hilang: lompati, supaya potongan
                // sesudahnya tidak tertahan di RAM sampai rekaman selesai.
                if c.pending[c.nextSeq] == nil, c.pending.count > 5, let first = c.pending.keys.min() {
                    NSLog("[Memoir] Bridge: potongan \(c.nextSeq)..\(first - 1) tidak datang, dilewati")
                    c.nextSeq = first
                }
                while let next = c.pending.removeValue(forKey: c.nextSeq) {
                    try? c.handle?.write(contentsOf: next)
                    c.bytes += next.count
                    c.nextSeq += 1
                }
            }

        case "preview":
            guard let requestID = msg["requestId"] as? String,
                  let b64 = msg["data"] as? String,
                  let bytes = Data(base64Encoded: b64) else { return }
            onPreview?(requestID, bytes)

        case "level":
            guard let requestID = msg["requestId"] as? String,
                  let value = msg["value"] as? Double else { return }
            onLevel?(requestID, Float(value))

        case "done":
            guard let requestID = msg["requestId"] as? String else { return }
            finishCapture(requestID: requestID, error: msg["error"] as? String)

        default:
            break
        }
    }

    /// Semua tab dari semua sambungan (profil) satu browser. nil = tidak ada yang tersambung. Panggil di dalam lock.
    private func mergedTabs(_ bundleID: String) -> [BrowserTab]? {
        let conns = connections.values.filter { $0.bundleID == bundleID }
        guard !conns.isEmpty else { return nil }
        return conns.sorted { $0.fd < $1.fd }.flatMap(\.tabs)
    }

    private func send(_ conn: Connection, _ object: [String: Any]) {
        guard let data = Frame.encode(object) else { return }
        conn.writeLock.lock(); defer { conn.writeLock.unlock() }
        _ = Frame.write(conn.fd, data)
    }

    // MARK: Perintah dari aplikasi

    var connectedBundles: Set<String> {
        locked { Set(connections.values.map(\.bundleID).filter { !$0.isEmpty }) }
    }

    /// Minta browser merekam tab. Rekaman ditulis ke `fileURL`. false = browser tidak tersambung.
    func requestCapture(bundleID: String, tabID: Int, requestID: String, fileURL: URL,
                        audioOnly: Bool = false, maxHeight: Int = 1080) -> Bool {
        let conn: Connection? = locked {
            // Kirim ke profil yang memiliki tab itu.
            let candidates = connections.values.filter { $0.bundleID == bundleID }
            guard capture == nil,
                  let conn = candidates.first(where: { $0.tabs.contains { $0.id == tabID } }) ?? candidates.first
            else { return nil }
            try? FileManager.default.removeItem(at: fileURL)
            FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            capture = Capture(requestID: requestID, bundleID: bundleID, fileURL: fileURL,
                              fd: conn.fd, handle: FileHandle(forWritingAtPath: fileURL.path))
            return conn
        }
        guard let conn else { return false }
        send(conn, ["type": "capture", "tabId": tabID, "requestId": requestID,
                    "audioOnly": audioOnly, "maxHeight": maxHeight])
        return true
    }

    func stop(requestID: String) {
        command("stop", requestID: requestID)
    }

    func setPaused(_ paused: Bool, requestID: String) {
        command(paused ? "pause" : "resume", requestID: requestID)
    }

    /// Batalkan permintaan yang belum dikonfirmasi.
    func cancel(requestID: String) {
        command("cancel", requestID: requestID)
        discardCapture(requestID: requestID)
    }

    /// Browser tidak merespons: tutup file dengan isi yang sudah diterima.
    func abort(requestID: String) {
        finishCapture(requestID: requestID, error: "Browser tidak merespons; rekaman disimpan sampai potongan terakhir yang diterima.")
    }

    private func command(_ type: String, requestID: String) {
        let conn: Connection? = locked {
            guard let c = capture, c.requestID == requestID else { return nil }
            return connections[c.fd]
        }
        if let conn { send(conn, ["type": type, "requestId": requestID]) }
    }

    private func discardCapture(requestID: String) {
        let url: URL? = locked {
            guard let c = capture, c.requestID == requestID else { return nil }
            try? c.handle?.close()
            capture = nil
            return c.fileURL
        }
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    private func finishCapture(requestID: String, error: String?) {
        let finished: Capture? = locked {
            guard let c = capture, c.requestID == requestID else { return nil }
            // Potongan yang belum tertulis (ada yang terlewat): tulis sesuai urutan.
            for seq in c.pending.keys.sorted() {
                if let d = c.pending[seq] { try? c.handle?.write(contentsOf: d); c.bytes += d.count }
            }
            c.pending = [:]
            try? c.handle?.close()
            capture = nil
            return c
        }
        guard let finished else { return }
        if finished.bytes == 0 {
            try? FileManager.default.removeItem(at: finished.fileURL)
            onFinished?(requestID, nil, finished.ext, error)
        } else {
            onFinished?(requestID, finished.fileURL, finished.ext, error)
        }
    }
}

// MARK: - Mode relay (dijalankan oleh Chrome sebagai native messaging host)

enum Relay {
    /// Chrome menjalankan host dengan argumen "chrome-extension://<id>/".
    static func isRelayInvocation(_ args: [String]) -> Bool {
        args.dropFirst().contains { $0.hasPrefix("chrome-extension://") }
    }

    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let link = Link()
        Thread.detachNewThread { link.connectLoop() }
        // stdin = pesan dari ekstensi. Chrome menutup stdin saat ekstensi memutus sambungan.
        while let frame = Frame.read(STDIN_FILENO) {
            link.sendToApp(frame)
        }
        exit(0)
    }

    private final class Link: @unchecked Sendable {
        private let lock = NSLock()
        private var fd: Int32 = -1

        func sendToApp(_ frame: Data) {
            lock.lock(); defer { lock.unlock() }
            guard fd >= 0 else { return } // aplikasi belum jalan: pesan dibuang
            _ = Frame.write(fd, frame)
        }

        /// Sambung ke aplikasi Memoir; kalau belum jalan, coba lagi tiap 2 detik.
        func connectLoop() {
            while true {
                if let socket = UnixSocket.connect(BridgeConfig.socketPath) {
                    if let hello = Frame.encode(Relay.helloInfo()), Frame.write(socket, hello) {
                        lock.lock(); fd = socket; lock.unlock()
                        toExtension(["type": "app", "connected": true])
                        while let frame = Frame.read(socket) {
                            _ = Frame.write(STDOUT_FILENO, frame)
                        }
                        lock.lock(); fd = -1; lock.unlock()
                        toExtension(["type": "app", "connected": false])
                    }
                    close(socket)
                }
                sleep(2)
            }
        }

        private func toExtension(_ object: [String: Any]) {
            if let data = Frame.encode(object) { _ = Frame.write(STDOUT_FILENO, data) }
        }
    }

    /// Browser yang menjalankan relay ini (proses induk).
    static func helloInfo() -> [String: Any] {
        let parent = NSRunningApplication(processIdentifier: getppid())
        return [
            "type": "relay",
            "bundleId": parent?.bundleIdentifier ?? "",
            "appName": parent?.localizedName ?? "",
        ]
    }
}
