import AppKit
import Darwin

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
