import Foundation

// MARK: - Data transkrip

/// Satu baris transkrip: kalimat/frasa + posisinya di rekaman (detik).
struct TranscriptSegment: Codable, Hashable {
    var start: Double
    var end: Double
    var text: String
}

struct Transcript: Codable, Hashable {
    var language: String
    /// Mesin transkrip yang dipakai (mis. "whisper-large-v3-turbo-q8_0").
    var engine: String
    var created: Date
    var segments: [TranscriptSegment]

    /// Teks polos dengan cap waktu, untuk disalin / disimpan ke .txt.
    var plainText: String {
        segments.map { "[\(Marker.format($0.start))] \($0.text)" }.joined(separator: "\n")
    }

    /// Transkrip untuk potongan [start, end] dari rekaman yang sama (waktu digeser ke awal potongan).
    func trimmed(start: Double, end: Double) -> Transcript {
        var copy = self
        copy.segments = segments
            .filter { $0.start >= start && $0.start <= end }
            .map { TranscriptSegment(start: $0.start - start, end: min($0.end, end) - start, text: $0.text) }
        return copy
    }
}

/// Transkrip disimpan seperti penanda: file pendamping tersembunyi di sebelah rekamannya,
/// `Memoir ….mp4` -> `.Memoir ….mp4.transcript.json`. File asli tidak diubah.
enum TranscriptStore {
    static func url(for file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent("." + file.lastPathComponent + ".transcript.json")
    }

    static func exists(for file: URL) -> Bool {
        FileManager.default.fileExists(atPath: url(for: file).path)
    }

    static func load(for file: URL) -> Transcript? {
        guard let data = try? Data(contentsOf: url(for: file)) else { return nil }
        return try? JSONDecoder().decode(Transcript.self, from: data)
    }

    static func save(_ transcript: Transcript, for file: URL) {
        if let data = try? JSONEncoder().encode(transcript) {
            try? data.write(to: url(for: file), options: .atomic)
        }
    }
}

/// Keadaan satu pekerjaan transkrip. Tidak ada entri = tidak sedang dikerjakan.
enum TranscriptJob: Equatable {
    /// Menunggu giliran (yang berjalan sudah mencapai batas).
    case queued
    /// Mengunduh model Whisper dari Hugging Face (0...1, hanya pemakaian pertama).
    case downloading(Double)
    /// Membuka / mengonversi audio dan memuat model.
    case preparing
    /// Sedang ditranskrip, 0...1.
    case running(Double)
    case failed(String)

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// Kemajuan yang dikirim dari mesin transkrip ke `RecorderModel`.
enum TranscriptStage: Sendable {
    case downloading(Double)
    case preparing
    case running(Double)
}

// MARK: - Penyusun segmen

/// Merapikan segmen mentah dari Whisper: membersihkan penanda non-ucapan,
/// menyambungkan fragmen pendek tanpa tanda baca, dan membuang duplikat batas potongan.
struct SegmentBuilder {
    /// Jeda maks (detik) agar fragmen tanpa titik tetap disambung ke baris sebelumnya.
    private static let mergeGap = 0.55
    /// Batas panjang (detik) satu baris gabungan.
    private static let maxMergedDuration = 14.0

    private var segments: [TranscriptSegment] = []

    mutating func add(start: Double, end: Double, rawText: String, noSpeechProb: Double = 0) {
        let cleaned = Self.clean(rawText)
        guard !cleaned.isEmpty else { return }
        guard !Self.isHallucination(cleaned, noSpeechProb: noSpeechProb) else { return }

        let safeStart = max(0, start)
        let safeEnd = max(safeStart, end)

        if let last = segments.last {
            // Hindari pengulangan persis pada batas dua chunk berurutan.
            if last.text.caseInsensitiveCompare(cleaned) == .orderedSame,
               safeStart - last.end < 2.0 {
                return
            }

            let endsSentence = last.text.last.map { ".?!".contains($0) } ?? false
            let gap = safeStart - last.end
            let combinedDuration = safeEnd - last.start
            if !endsSentence, gap <= Self.mergeGap, combinedDuration <= Self.maxMergedDuration {
                segments[segments.count - 1].text += " " + cleaned
                segments[segments.count - 1].end = max(last.end, safeEnd)
                return
            }
        }

        segments.append(TranscriptSegment(start: safeStart, end: safeEnd, text: cleaned))
    }

    mutating func finish() -> [TranscriptSegment] {
        segments
    }

    /// Bersihkan penanda non-ucapan bawaan Whisper (mis. `[BLANK_AUDIO]`, `(music)`)
    /// serta rapikan spasi berlebih.
    static func clean(_ text: String) -> String {
        var stripped = text.replacingOccurrences(
            of: #"(?i)[\[\(](?:blank[\s_]?audio|no[\s_]?speech|music|musik|silence|hening|noise|derau|applause|tepuk[\s_]?tangan|laughter|tertawa|inaudible|cheering|clapping|cough(?:ing)?|sigh(?:ing)?)[\]\)]"#,
            with: " ",
            options: .regularExpression
        )
        stripped = stripped.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        // Whisper kadang "macet" mengulang frasa yang sama berkali-kali: sisakan satu.
        stripped = stripped.replacingOccurrences(
            of: #"(?i)\b(.{3,60}?)(?:[\s,.]+\1){3,}"#,
            with: "$1",
            options: .regularExpression
        )
        return stripped
    }

    /// Kalimat yang sering "dikarang" Whisper saat tidak ada ucapan (hening, musik, derau):
    /// penutup video ala YouTube, kredit subtitle, atau gema dari konteks awal.
    private static let phantomPhrases = [
        "terima kasih telah menonton", "terima kasih sudah menonton", "terima kasih atas perhatiannya dan sampai jumpa",
        "sampai jumpa di video selanjutnya", "sampai jumpa di video berikutnya",
        "jangan lupa like", "jangan lupa subscribe", "like dan subscribe", "like, share, dan subscribe",
        "subtitle by", "subtitles by", "terjemahan oleh", "diterjemahkan oleh", "amara.org",
        "berikut transkrip rapat", "istilah teknis tetap dalam bahasa inggris",
    ]

    static func isHallucination(_ text: String, noSpeechProb: Double) -> Bool {
        // Model sendiri hampir yakin tidak ada ucapan di bagian ini.
        if noSpeechProb > 0.85 { return true }
        let lowered = text.lowercased()
        let words = lowered.split(separator: " ").count
        // Frasa hantu hanya dibuang bila berdiri sendiri (baris pendek), bukan bagian kalimat panjang.
        return words <= 12 && phantomPhrases.contains { lowered.contains($0) }
    }
}
