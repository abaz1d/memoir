import Foundation

// MARK: - Pemulihan rekaman yang terputus

/// File rekaman mentah ditulis ke folder khusus (bukan folder sementara sistem), sehingga bila app
/// crash / di-force quit / Mac mati mendadak, sisa rekamannya masih ada dan dipindahkan ke folder
/// rekaman saat Memoir dibuka lagi. Pada file .mov, penulisnya bersifat fragmented (lihat
/// `CaptureEngine.start`), jadi hasilnya tetap bisa diputar sampai detik terakhir yang sempat tertulis.
enum Recovery {
    /// Folder kerja rekaman yang sedang berjalan.
    static var dir: URL {
        let url = BridgeConfig.supportDir.appendingPathComponent("Recovery", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// File kerja baru di folder pemulihan.
    static func workFile(_ name: String) -> URL {
        dir.appendingPathComponent(name)
    }

    /// File lebih kecil dari ini dianggap kosong (tidak ada isi yang layak diselamatkan).
    static let minimumUsefulBytes = 4_096

    /// Pindahkan sisa rekaman di `source` ke `folder`. Mengembalikan file yang berhasil dipulihkan.
    /// Hanya dipanggil saat app baru dibuka, ketika dipastikan tidak ada rekaman yang sedang berjalan.
    @discardableResult
    static func recoverInterrupted(from source: URL = Recovery.dir, into folder: URL) -> [URL] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let items = try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: keys,
                                                      options: [.skipsHiddenFiles]) else { return [] }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)

        var recovered: [URL] = []
        for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let values = try? item.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let name = item.lastPathComponent
            // Sisa proses penggabungan audio atau file kosong: tidak berguna.
            if name.hasSuffix(".mix.m4a") || (values.fileSize ?? 0) < minimumUsefulBytes {
                try? fm.removeItem(at: item)
                continue
            }
            let ext = sniffExtension(of: item)
            let stamp = DateFormatter()
            stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let when = stamp.string(from: values.contentModificationDate ?? Date())
            let kind = name.hasPrefix("memoir-mic-") || name.hasPrefix("memoir-latemic-") ? " (mic)" : ""
            let dest = uniqueURL(in: folder, base: "Memoir recovered \(when)\(kind)", ext: ext)
            do {
                try fm.moveItem(at: item, to: dest)
                recovered.append(dest)
                Log.recovery.notice("dipulihkan: \(dest.lastPathComponent, privacy: .public)")
            } catch {
                Log.recovery.error("gagal memulihkan \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return recovered
    }

    /// Tebak jenis file dari isinya (file `.part` dari ekstensi Chrome tidak membawa ekstensi asli).
    static func sniffExtension(of url: URL) -> String {
        let known = ["mov", "mp4", "m4a", "webm"]
        let current = url.pathExtension.lowercased()
        if known.contains(current) { return current }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "webm" }
        defer { try? handle.close() }
        let head = [UInt8]((try? handle.read(upToCount: 12)) ?? Data())
        return sniffExtension(header: head)
    }

    static func sniffExtension(header head: [UInt8]) -> String {
        // WebM / Matroska: EBML magic number.
        if head.count >= 4, head[0] == 0x1A, head[1] == 0x45, head[2] == 0xDF, head[3] == 0xA3 { return "webm" }
        // Keluarga MP4/QuickTime: "ftyp" di offset 4, lalu merek file.
        if head.count >= 12, head[4] == 0x66, head[5] == 0x74, head[6] == 0x79, head[7] == 0x70 {
            let brand = String(bytes: head[8..<12], encoding: .ascii) ?? ""
            if brand == "M4A " { return "m4a" }
            if brand == "qt  " { return "mov" }
            return "mp4"
        }
        return "webm"
    }

    private static func uniqueURL(in folder: URL, base: String, ext: String) -> URL {
        let fm = FileManager.default
        var candidate = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }
}

// MARK: - Penjaga ruang disk

enum DiskGuard {
    /// Di bawah ini: tampilkan peringatan sekali per rekaman.
    static let warnBytes: Int64 = 2 * 1024 * 1024 * 1024
    /// Di bawah ini saat berjalan: hentikan dan simpan rekaman supaya file tidak rusak.
    static let stopBytes: Int64 = 300 * 1024 * 1024
    /// Di bawah ini: tolak memulai rekaman baru.
    static let minimumToStartBytes: Int64 = 500 * 1024 * 1024

    enum Level: Equatable { case ok, low, critical }

    /// `nil` = ruang tidak diketahui; jangan menghalangi rekaman karena itu.
    static func level(forAvailable bytes: Int64?) -> Level {
        guard let bytes else { return .ok }
        if bytes < stopBytes { return .critical }
        if bytes < warnBytes { return .low }
        return .ok
    }

    static func canStart(availableBytes bytes: Int64?) -> Bool {
        guard let bytes else { return true }
        return bytes >= minimumToStartBytes
    }

    static func availableBytes(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// Ruang terkecil dari volume tempat file kerja dan folder hasil akhir berada.
    static func lowestAvailable(folder: URL) -> Int64? {
        [availableBytes(at: Recovery.dir), availableBytes(at: folder)].compactMap { $0 }.min()
    }
}
