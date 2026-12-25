import AppKit
import Darwin

/// Menerima sambungan dari relay, menyimpan daftar tab per browser, dan menulis rekaman tab ke file.
/// Callback dipanggil dari thread latar; penerima harus pindah sendiri ke main actor.
final class Bridge: @unchecked Sendable {
    struct Status {
        let requestID: String
        let state: String          // confirm | confirmed | recording | cancelled | error
        let message: String?
        /// Hanya pada `confirm`: shortcut ekstensi, dan apakah ikonnya di-pin di toolbar.
        var shortcut = ""
        var isOnToolbar = true
        /// Tinggi bagian atas browser di atas halaman web.
        var topHeight: Double?
    }

    /// bundleID browser, daftar tab & jendela (nil = browser terputus).
    var onTabs: ((String, [BrowserTab]?, [BrowserWindow]?) -> Void)?
    var onStatus: ((Status) -> Void)?
    /// requestID, file rekaman (nil bila kosong), ekstensi file, pesan error.
    var onFinished: ((String, URL?, String, String?) -> Void)?
    /// requestID, gambar JPEG kecil dari tab yang sedang direkam (untuk PiP).
    var onPreview: ((String, Data) -> Void)?
    /// requestID, level suara tab 0...1 (untuk gelombang di notch).
    var onLevel: ((String, Float) -> Void)?
    /// requestID, supported, jumlah coretan di tab (opsional), keluar mode gambar via Esc.
    var onAnnotateState: ((String, Bool, Int?, Bool) -> Void)?
    /// requestID, aksi kontrol dari popup ekstensi.
    var onControl: ((String, [String: Any]) -> Void)?
    /// Dipanggil setelah manifest native host selesai didaftarkan di latar belakang.
    var onManifestsUpdated: (() -> Void)?

    private final class Connection {
        let fd: Int32
        var bundleID = ""
        /// Tab dari profil Chrome yang memakai sambungan ini (tiap profil = satu sambungan).
        var tabs: [BrowserTab] = []
        /// Jendela browser milik sambungan ini.
        var windows: [BrowserWindow] = []
        /// Versi ekstensi, dilaporkan lewat pesan "hello".
        var version: String?
        let writeLock = NSLock()
        init(fd: Int32) { self.fd = fd }
    }

    private final class Capture {
        let requestID: String
        let fileURL: URL
        let fd: Int32
        var handle: FileHandle?
        var nextSeq = 0
        var pending: [Int: Data] = [:]
        var bytes = 0
        var ext = "webm"
        init(requestID: String, fileURL: URL, fd: Int32, handle: FileHandle?) {
            self.requestID = requestID
            self.fileURL = fileURL
            self.fd = fd
            self.handle = handle
        }
    }

    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var connections: [Int32: Connection] = [:]
    private var capture: Capture?
    private var _registeredIn: [String] = []

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    // MARK: Start

    /// Browser tempat Memoir terdaftar sebagai native host (untuk diagnosis di notch).
    var registeredIn: [String] { locked { _registeredIn } }
    var isListening: Bool { listenFD >= 0 }

    /// Browser yang sedang tersambung: bundle ID + jumlah tab.
    var connectionSummary: [(bundleID: String, tabs: Int)] {
        locked {
            connections.values.map { (bundleID: $0.bundleID.isEmpty ? "(belum dikenal)" : $0.bundleID, tabs: $0.tabs.count) }
        }
    }

    /// Browser yang ekstensinya tersambung, digabung antar profil.
    var links: [BrowserLink] {
        locked {
            BrowserLink.merge(connections.values.filter { !$0.bundleID.isEmpty }.map {
                BrowserLink(bundleID: $0.bundleID, profiles: 1, tabs: $0.tabs.count, version: $0.version)
            })
        }
    }

    func start() {
        signal(SIGPIPE, SIG_IGN)
        startListening()
        // Salin biner + codesign dijalankan di latar belakang agar tidak memblokir peluncuran UI.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let written = Self.installHostManifests()
            guard let self else { return }
            self.locked { self._registeredIn = written }
            self.onManifestsUpdated?()
        }
    }

    /// Daftar ulang ke browser dan buka ulang socket bila hilang. Dipanggil dari tombol "Hubungkan".
    /// false = socket gagal dibuka.
    func restart() async -> Bool {
        let written = await Task.detached(priority: .utility) {
            Self.installHostManifests()
        }.value
        locked { _registeredIn = written }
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
    /// Mengembalikan folder browser yang berhasil ditulisi.
    @discardableResult
    static func installHostManifests() -> [String] {
        guard let exe = Bundle.main.executableURL else { return [] }
        let fm = FileManager.default

        // Salin biner (beserta whisper.framework bila ada) ke ~/Library/Application Support/Memoir
        // supaya Chrome tidak perlu akses ke folder Documents dan relay tetap ada saat app di-build ulang.
        // Hapus dulu lalu salin: proses relay yang sedang jalan tetap memakai file lamanya.
        try? fm.createDirectory(at: BridgeConfig.supportDir, withIntermediateDirectories: true)
        let relay = BridgeConfig.supportDir.appendingPathComponent("memoir-bridge")
        let relayFW = BridgeConfig.supportDir.appendingPathComponent("whisper.framework")
        let srcFW = [
            Bundle.main.privateFrameworksURL?.appendingPathComponent("whisper.framework"),
            exe.deletingLastPathComponent().appendingPathComponent("whisper.framework"),
        ].compactMap { $0 }.first { fm.fileExists(atPath: $0.path) }

        try? fm.removeItem(at: relay)
        try? fm.removeItem(at: relayFW)
        var hostPath = exe.path
        let copiedFW = srcFW.map { (try? fm.copyItem(at: $0, to: relayFW)) != nil } ?? true
        if copiedFW, (try? fm.copyItem(at: exe, to: relay)) != nil {
            // Salinan di luar .app perlu ditandatangani ulang (ad-hoc) supaya macOS mau menjalankannya.
            // /usr/bin/codesign hanya ada bila Command Line Tools terpasang; kalau tidak ada atau gagal,
            // pakai biner asli di dalam Memoir.app saja.
            let signAdHoc: (URL) -> Bool = { target in
                guard fm.isExecutableFile(atPath: "/usr/bin/codesign") else { return false }
                let sign = Process()
                sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                sign.arguments = ["--force", "--sign", "-", target.path]
                sign.standardOutput = FileHandle.nullDevice
                sign.standardError = FileHandle.nullDevice
                guard (try? sign.run()) != nil else { return false }
                sign.waitUntilExit()
                return sign.terminationStatus == 0
            }
            let fwOK = (srcFW == nil) || signAdHoc(relayFW)
            if fwOK, signAdHoc(relay) {
                hostPath = relay.path
            } else {
                Log.bridge.error("menandatangani relay gagal; memakai biner di dalam Memoir.app")
                try? fm.removeItem(at: relay)
                try? fm.removeItem(at: relayFW)
            }
        } else {
            Log.bridge.error("menyalin relay keluar dari .app gagal; memakai biner di dalam Memoir.app")
            try? fm.removeItem(at: relayFW)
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
        else {
            Log.bridge.error("membuat manifest native messaging gagal")
            return []
        }
        let support = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        var written: [String] = []
        for dir in Browsers.chromiumAppSupportDirs {
            let browser = support.appendingPathComponent(dir)
            guard fm.fileExists(atPath: browser.path) else { continue }
            let hosts = browser.appendingPathComponent("NativeMessagingHosts", isDirectory: true)
            try? fm.createDirectory(at: hosts, withIntermediateDirectories: true)
            do {
                try data.write(to: hosts.appendingPathComponent("\(BridgeConfig.hostName).json"), options: .atomic)
                written.append(dir)
            } catch {
                Log.bridge.error("menulis manifest ke \(dir, privacy: .public) gagal: \(error.localizedDescription, privacy: .public)")
            }
        }
        return written
    }

    // MARK: Baca pesan

    private func readLoop(_ conn: Connection) {
        while let data = Frame.read(conn.fd) {
            // Thread ini hidup selama Chrome tersambung dan tidak punya run loop yang mengosongkan objek sementara.
            // Tanpa pool per pesan, sisa JSON dari setiap pesan bisa menumpuk di RAM sampai sambungannya putus.
            autoreleasepool {
                guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let type = object["type"] as? String else { return }
                handle(type, object, conn)
            }
        }
        close(conn.fd)

        let (bundle, remainingTabs, remainingWins, lostCapture) = locked { () -> (String, [BrowserTab]?, [BrowserWindow]?, String?) in
            connections[conn.fd] = nil
            let lost = capture?.fd == conn.fd ? capture?.requestID : nil
            return (conn.bundleID, mergedTabs(conn.bundleID), mergedWindows(conn.bundleID), lost)
        }
        if let lostCapture {
            Log.bridge.error("koneksi bridge terputus saat merekam: \(lostCapture, privacy: .public)")
            finishCapture(requestID: lostCapture, error: L10n.bridgeDisconnectedError)
        }
        if !bundle.isEmpty { onTabs?(bundle, remainingTabs, remainingWins) }
    }

    private func handle(_ type: String, _ msg: [String: Any], _ conn: Connection) {
        switch type {
        case "relay":
            // Pesan pertama dari relay: browser mana yang menjalankannya.
            let bundle = (msg["bundleId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "unknown.browser"
            locked { conn.bundleID = bundle }
            send(conn, ["type": "getTabs"])

        case "hello":
            // Daftar tab menyusul setelah pesan ini, dan sekaligus menyegarkan tampilan.
            let version = msg["version"] as? String
            locked { conn.version = version }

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
            let winList = (msg["windows"] as? [[String: Any]] ?? []).compactMap { w -> BrowserWindow? in
                guard let id = w["id"] as? Int else { return nil }
                return BrowserWindow(id: id,
                                     left: (w["left"] as? NSNumber)?.doubleValue ?? 0,
                                     top: (w["top"] as? NSNumber)?.doubleValue ?? 0,
                                     width: (w["width"] as? NSNumber)?.doubleValue ?? 0,
                                     height: (w["height"] as? NSNumber)?.doubleValue ?? 0,
                                     focused: w["focused"] as? Bool ?? false,
                                     incognito: w["incognito"] as? Bool ?? false)
            }
            // Gabungkan dengan tab & jendela dari profil lain di browser yang sama.
            let (bundle, merged, mergedWins) = locked { () -> (String, [BrowserTab]?, [BrowserWindow]?) in
                conn.tabs = list
                conn.windows = winList
                return (conn.bundleID, mergedTabs(conn.bundleID), mergedWindows(conn.bundleID))
            }
            if !bundle.isEmpty { onTabs?(bundle, merged ?? [], mergedWins ?? []) }

        case "status":
            guard let requestID = msg["requestId"] as? String, let state = msg["state"] as? String else { return }
            if (state == "recording" || state == "confirmed"), let mime = msg["mime"] as? String {
                locked {
                    if capture?.requestID == requestID {
                        capture?.ext = mime.hasPrefix("video/mp4") ? "mp4"
                            : mime.hasPrefix("audio/mp4") ? "m4a" : "webm"
                    }
                }
            }
            if state == "cancelled" || state == "error" { discardCapture(requestID: requestID) }
            onStatus?(Status(requestID: requestID, state: state, message: msg["message"] as? String,
                             shortcut: msg["shortcut"] as? String ?? "",
                             isOnToolbar: msg["isOnToolbar"] as? Bool ?? true,
                             topHeight: (msg["topHeight"] as? NSNumber)?.doubleValue))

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
                    do { try c.handle?.write(contentsOf: next) } catch {
                        Log.bridge.error("menulis potongan rekaman gagal: \(error.localizedDescription, privacy: .public)")
                    }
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

        case "annotateState":
            guard let requestID = msg["requestId"] as? String else { return }
            let supported = msg["supported"] as? Bool ?? true
            let count = msg["count"] as? Int
            let escape = msg["escape"] as? Bool ?? false
            onAnnotateState?(requestID, supported, count, escape)

        case "control":
            guard let requestID = msg["requestId"] as? String else { return }
            onControl?(requestID, msg)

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

    /// Semua jendela browser dari semua sambungan (profil) satu browser. Panggil di dalam lock.
    private func mergedWindows(_ bundleID: String) -> [BrowserWindow]? {
        let conns = connections.values.filter { $0.bundleID == bundleID }
        guard !conns.isEmpty else { return nil }
        var seen = Set<Int>()
        return conns.sorted { $0.fd < $1.fd }.flatMap(\.windows).filter { seen.insert($0.id).inserted }
    }

    private func send(_ conn: Connection, _ object: [String: Any]) {
        guard let data = Frame.encode(object) else { return }
        conn.writeLock.lock(); defer { conn.writeLock.unlock() }
        _ = Frame.write(conn.fd, data)
    }

    // MARK: Perintah dari aplikasi

    /// Minta browser merekam tab. Rekaman ditulis ke `fileURL`. false = browser tidak tersambung.
    func requestCapture(bundleID: String, tabID: Int, requestID: String, fileURL: URL,
                        audioOnly: Bool = false, maxHeight: Int = 1080, deferStart: Bool = false) -> Bool {
        let conn: Connection? = locked {
            // Kirim ke profil yang memiliki tab itu.
            let candidates = connections.values.filter { $0.bundleID == bundleID }
            guard capture == nil,
                  let conn = candidates.first(where: { $0.tabs.contains { $0.id == tabID } }) ?? candidates.first
            else { return nil }
            try? FileManager.default.removeItem(at: fileURL)
            FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            capture = Capture(requestID: requestID, fileURL: fileURL,
                              fd: conn.fd, handle: FileHandle(forWritingAtPath: fileURL.path))
            return conn
        }
        guard let conn else { return false }
        send(conn, ["type": "capture", "tabId": tabID, "requestId": requestID,
                    "audioOnly": audioOnly, "maxHeight": maxHeight, "deferStart": deferStart])
        return true
    }

    /// Mulai merekam tab yang sudah dikonfirmasi setelah hitung mundur di notch selesai.
    func beginTabRecording(requestID: String) {
        command("begin", requestID: requestID)
    }

    func stop(requestID: String) {
        command("stop", requestID: requestID)
    }

    func setPaused(_ paused: Bool, requestID: String) {
        command(paused ? "pause" : "resume", requestID: requestID)
    }

    func focusTab(tabID: Int, requestID: String) {
        let conn: Connection? = locked {
            guard let c = capture, c.requestID == requestID else { return nil }
            return connections[c.fd]
        }
        if let conn { send(conn, ["type": "focusTab", "tabId": tabID, "requestId": requestID]) }
    }

    func sendAnnotation(_ fields: [String: Any], requestID: String) {
        sendCaptureMessage(type: "annotate", fields: fields, requestID: requestID)
    }

    /// Kirim status tombol aksi rekaman terbaru ke ekstensi agar tampilan popup selalu sinkron.
    func sendControlState(_ fields: [String: Any], requestID: String) {
        sendCaptureMessage(type: "controlState", fields: fields, requestID: requestID)
    }

    /// Notch terbuka = pratinjau tab tajam & mulus; tertutup = kecil & jarang.
    func sendPreviewDetail(open: Bool, requestID: String) {
        sendCaptureMessage(type: "previewDetail", fields: ["open": open], requestID: requestID)
    }

    private func sendCaptureMessage(type: String, fields: [String: Any], requestID: String) {
        let conn: Connection? = locked {
            guard let c = capture, c.requestID == requestID else { return nil }
            return connections[c.fd]
        }
        guard let conn else { return }
        var payload = fields
        payload["type"] = type
        payload["requestId"] = requestID
        send(conn, payload)
    }

    /// Batalkan permintaan yang belum dikonfirmasi.
    func cancel(requestID: String) {
        command("cancel", requestID: requestID)
        discardCapture(requestID: requestID)
    }

    /// Browser tidak merespons: tutup file dengan isi yang sudah diterima.
    func abort(requestID: String) {
        finishCapture(requestID: requestID, error: L10n.bridgeUnresponsiveAbort)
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
                if let d = c.pending[seq] {
                    do { try c.handle?.write(contentsOf: d) } catch {
                        Log.bridge.error("menulis potongan terakhir gagal: \(error.localizedDescription, privacy: .public)")
                    }
                    c.bytes += d.count
                }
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
