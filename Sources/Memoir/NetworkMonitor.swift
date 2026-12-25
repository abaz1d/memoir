import Darwin
import Foundation
import Network
import SwiftUI

/// Ping (waktu koneksi TCP ke 1.1.1.1) + kecepatan download/upload Mac saat ini.
/// Hanya berjalan selama panel notch terbuka.
@MainActor
final class NetworkMonitor: ObservableObject {
    @Published private(set) var pingMs: Int?
    @Published private(set) var downBps: Double = 0
    @Published private(set) var upBps: Double = 0
    @Published private(set) var hasPinged = false

    private var timer: Timer?
    private var users = 0
    private var tick = 0
    private var pinging = false
    private var last: (rx: UInt64, tx: UInt64, time: CFAbsoluteTime)?

    func start() {
        users += 1
        guard users == 1 else { return }
        last = nil
        tick = 0
        sample()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        users = max(users - 1, 0)
        guard users == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    private func sample() {
        if let now = Self.counters() {
            let time = CFAbsoluteTimeGetCurrent()
            if let last, time > last.time {
                let dt = time - last.time
                downBps = now.rx >= last.rx ? Double(now.rx - last.rx) / dt : 0
                upBps = now.tx >= last.tx ? Double(now.tx - last.tx) / dt : 0
            }
            last = (now.rx, now.tx, time)
        }
        if tick % 2 == 0 { ping() }   // ping tiap 2 detik
        tick += 1
    }

    // MARK: - Ping

    private func ping() {
        guard !pinging else { return }
        pinging = true
        let start = CFAbsoluteTimeGetCurrent()
        let connection = NWConnection(host: "1.1.1.1", port: 443, using: .tcp)
        let once = Once()
        let finish: @Sendable (Int?) -> Void = { [weak self] ms in
            connection.cancel()
            Task { @MainActor in
                guard let self else { return }
                self.pingMs = ms
                self.hasPinged = true
                self.pinging = false
            }
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if once.claim() { finish(Int((CFAbsoluteTimeGetCurrent() - start) * 1000)) }
            case .failed, .waiting:
                if once.claim() { finish(nil) }
            default:
                break
            }
        }
        connection.start(queue: .global(qos: .utility))
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            if once.claim() { finish(nil) }
        }
    }

    // MARK: - Byte counter antarmuka jaringan

    /// Total byte masuk/keluar di antarmuka fisik (en*: Wi-Fi/Ethernet). Loopback & VPN tidak dihitung
    /// supaya tidak terhitung dobel.
    nonisolated static func counters() -> (rx: UInt64, tx: UInt64)? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return nil }

        var rx: UInt64 = 0
        var tx: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2,
                   offset + MemoryLayout<if_msghdr2>.size <= length {
                    let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(info.ifm_index), &name) != nil,
                       String(cString: name).hasPrefix("en") {
                        rx += info.ifm_data.ifi_ibytes
                        tx += info.ifm_data.ifi_obytes
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return (rx, tx)
    }
}

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

/// Baris di kiri & kanan notch saat panel terbuka: ping di kiri, ↓/↑ di kanan.
struct NetworkStatsView: View {
    @ObservedObject var monitor: NetworkMonitor
    var notchWidth: CGFloat
    var height: CGFloat
    /// Ruang di kanan untuk tombol pengaturan/pin/tutup.
    var trailingReserve: CGFloat = 0
    @AppStorage("memoir.language") private var langRaw = AppLanguage.system.rawValue

    var body: some View {
        HStack(spacing: 0) {
            // Kiri: ping dan kecepatan internet. Panel sempit: satuan disingkat dulu, lalu kecepatannya disembunyikan.
            HStack(spacing: 11) {
                ping.fixedSize()
                ViewThatFits(in: .horizontal) {
                    speed(compact: false)
                    speed(compact: true)
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            .padding(.leading, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: notchWidth)
            // Kanan: pembuatnya, di sebelah tombol panel.
            ViewThatFits(in: .horizontal) {
                Text(L10n.authorName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.66))
                    .fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            .padding(.trailing, trailingReserve)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: height)
        .foregroundColor(.white)
        .allowsHitTesting(false)
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    private var pingColor: Color {
        guard let ms = monitor.pingMs else { return monitor.hasPinged ? .red : .gray }
        if ms < 80 { return .green }
        if ms < 200 { return .yellow }
        return .orange
    }

    private var ping: some View {
        HStack(spacing: 5) {
            Circle().fill(pingColor).frame(width: 6, height: 6)
            if let ms = monitor.pingMs {
                Text("\(ms) ms")
            } else {
                Text(monitor.hasPinged ? L10n.networkOffline : "…").foregroundColor(.white.opacity(0.6))
            }
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .tip(L10n.pingHelp)
    }

    private func speed(compact: Bool) -> some View {
        HStack(spacing: compact ? 7 : 12) {
            SpeedRow(symbol: "arrow.down", tint: .green, bytesPerSecond: monitor.downBps, compact: compact)
            SpeedRow(symbol: "arrow.up", tint: Color(red: 0.35, green: 0.62, blue: 1.0), bytesPerSecond: monitor.upBps, compact: compact)
        }
        .fixedSize()
    }
}

/// Satu baris kecepatan: panah + angka rapat (3 pt) + satuan redup agar pasangan ↓ dan ↑ mudah dibaca.
private struct SpeedRow: View {
    var symbol: String
    var tint: Color
    var bytesPerSecond: Double
    var compact = false

    private var parts: (value: String, unit: String) {
        if bytesPerSecond >= 1_000_000 { return (String(format: "%.1f", bytesPerSecond / 1_000_000), compact ? "M" : "MB/s") }
        return (String(format: "%.0f", bytesPerSecond / 1_000), compact ? "K" : "KB/s")
    }

    private var active: Bool { bytesPerSecond >= 1_000 }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(tint.opacity(active ? 1 : 0.5))

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(parts.value)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(.white.opacity(active ? 1 : 0.6))
                Text(parts.unit)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.55))
            }
        }
        .animation(.easeOut(duration: 0.2), value: active)
    }
}
