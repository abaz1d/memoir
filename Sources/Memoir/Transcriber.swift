import AVFoundation
import Speech

// MARK: - Data transkrip

/// Satu baris transkrip: kalimat/frasa + posisinya di rekaman (detik).
struct TranscriptSegment: Codable, Hashable {
    var start: Double
    var end: Double
    var text: String
}

struct Transcript: Codable, Hashable {
    var language: String
    /// Modul Apple yang dipakai ("SpeechTranscriber" / "DictationTranscriber").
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
    /// Membuka audio / menyiapkan model bahasa.
    case preparing
    /// Sedang ditranskrip, 0...1.
    case running(Double)
    case failed(String)

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

// MARK: - Penyusun baris

/// Menyusun hasil pengenalan (kata demi kata, dengan cap waktu) jadi baris-baris pendek.
/// Baris baru dimulai di akhir kalimat, setelah jeda bicara, atau bila baris sudah terlalu panjang.
@available(macOS 26.0, *)
struct SegmentBuilder {
    /// Jeda bicara (detik) yang dianggap pergantian baris.
    private static let pause = 1.0
    /// Panjang maksimum satu baris (detik), untuk ucapan tanpa tanda baca.
    private static let maxLength = 15.0

    private var segments: [TranscriptSegment] = []
    private var text = ""
    private var start: Double?
    private var end: Double = 0

    mutating func add(_ result: AttributedString, range: CMTimeRange) {
        let resultStart = range.start.seconds.isFinite ? range.start.seconds : end
        let resultEnd = range.end.seconds.isFinite ? range.end.seconds : resultStart
        var atResultStart = true

        for run in result.runs {
            let piece = String(result[run.range].characters)
            let word = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty else {
                if !text.isEmpty, text.last?.isWhitespace == false { text += " " }
                continue
            }

            // Cap waktu per kata; bila modelnya tidak memberi, pakai rentang hasilnya.
            var wordStart = max(end, resultStart)
            var wordEnd = max(wordStart, resultEnd)
            if let time = run.audioTimeRange, time.start.seconds.isFinite {
                wordStart = time.start.seconds
                wordEnd = time.end.seconds.isFinite ? time.end.seconds : wordStart
            }

            if start != nil, wordStart - end >= Self.pause { flush() }
            if start == nil { start = wordStart }

            // Antar-hasil belum tentu diawali spasi.
            if atResultStart, let last = text.last, !last.isWhitespace,
               let head = piece.first, !head.isWhitespace {
                text += " "
            }
            atResultStart = false
            text += piece
            end = max(end, wordEnd)

            if let last = word.last, ".?!".contains(last) {
                flush()
            } else if let began = start, end - began >= Self.maxLength {
                flush()
            }
        }
    }

    mutating func finish() -> [TranscriptSegment] {
        flush()
        return segments
    }

    private mutating func flush() {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !line.isEmpty, let began = start {
            segments.append(TranscriptSegment(start: began, end: max(end, began), text: line))
        }
        text = ""
        start = nil
    }
}

// MARK: - Mesin transkrip (Apple Speech, di perangkat)

/// Ucapan -> teks bahasa Indonesia memakai model bawaan macOS (SpeechAnalyzer, macOS 26+).
/// Modelnya milik sistem: tidak menambah ukuran Memoir, bekerja offline, dan dilepas dari memori
/// begitu transkrip selesai. Semua fungsi di sini berjalan di luar main thread.
enum SpeechEngine {
    static let language = "id-ID"

    enum Failure: LocalizedError {
        case needsNewerOS, languageUnavailable, noAudio
        /// Ada track suara, tapi gagal dibaca; isinya pesan asli dari macOS.
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .needsNewerOS: return "Transkrip butuh macOS 26 atau lebih baru."
            case .languageUnavailable: return "Model bahasa Indonesia tidak tersedia di Mac ini."
            case .noAudio: return "Rekaman ini tidak punya track suara."
            case .unreadable(let detail): return "Suara rekaman tidak bisa dibaca (\(detail))."
            }
        }
    }

    /// `onProgress` dipanggil dari thread latar: 0 saat analisis mulai, lalu tiap kemajuan ±1%.
    static func transcribe(_ url: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws -> Transcript {
        guard #available(macOS 26.0, *) else { throw Failure.needsNewerOS }
        let audio = try await openAudio(url)
        defer {
            if let temp = audio.temp { try? FileManager.default.removeItem(at: temp) }
        }
        return try await analyze(audio.file, onProgress: onProgress)
    }

    /// macOS menolak karena sesi analisis lain masih berjalan (batas sumber daya sistem).
    static func isBusy(_ error: Error) -> Bool {
        if #available(macOS 26.0, *), let speech = error as? SFSpeechError {
            return speech.code == .insufficientResources
        }
        return false
    }

    static func describe(_ error: Error) -> String {
        if let failure = error as? Failure, let text = failure.errorDescription { return text }
        if #available(macOS 26.0, *), let speech = error as? SFSpeechError {
            if speech.code == .insufficientResources {
                return "Mac sedang sibuk memproses ucapan lain. Coba lagi sebentar."
            }
            if speech.code == .noModel {
                return "Model bahasa Indonesia belum terpasang. Sambungkan internet, lalu coba lagi."
            }
        }
        return error.localizedDescription
    }

    // MARK: Audio

    /// Audio maupun video dibaca langsung dari filenya (hanya track suaranya), tanpa file sementara.
    /// Bila tidak bisa (beberapa track suara, atau wadah yang tidak terbaca langsung seperti MP4
    /// hasil rekam tab), suaranya di-decode dan dicampur dulu ke file PCM kecil sementara.
    private static func openAudio(_ url: URL) async throws -> (file: AVAudioFile, temp: URL?) {
        let asset = AVURLAsset(url: url)
        let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        if tracks.count <= 1, let file = try? AVAudioFile(forReading: url), file.length > 0 {
            return (file, nil)
        }
        guard !tracks.isEmpty else { throw Failure.noAudio }

        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("memoir-stt-\(UUID().uuidString).caf")
        do {
            try decodeAudio(asset, tracks: tracks, to: temp)
            let file = try AVAudioFile(forReading: temp)
            guard file.length > 0 else { throw Failure.noAudio }
            return (file, temp)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            if error is CancellationError || error is Failure { throw error }
            throw Failure.unreadable(error.localizedDescription)
        }
    }

    /// Decode semua track suara, campur jadi mono 16 kHz (cukup untuk pengenalan ucapan, ±115 MB per jam),
    /// lalu tulis ke `dest`. Tidak bergantung pada jenis wadah atau codec selama macOS bisa memutarnya.
    private static func decodeAudio(_ asset: AVURLAsset, tracks: [AVAssetTrack], to dest: URL) throws {
        let rate = 16_000.0
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate,
                                         channels: 1, interleaved: true) else { throw Failure.noAudio }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure.unreadable("format suara tidak didukung") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure.noAudio }

        let writer = try AVAudioFile(forWriting: dest, settings: format.settings,
                                     commonFormat: .pcmFormatInt16, interleaved: true)
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { continue }
            buffer.frameLength = frames
            let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
            guard status == noErr else { continue }
            try writer.write(from: buffer)
        }
        if reader.status == .failed { throw reader.error ?? Failure.noAudio }
    }

    // MARK: Analisis

    @available(macOS 26.0, *)
    private static func analyze(_ file: AVAudioFile,
                                onProgress: @escaping @Sendable (Double) -> Void) async throws -> Transcript {
        let wanted = Locale(identifier: language)
        let rate = file.processingFormat.sampleRate
        let duration = rate > 0 ? Double(file.length) / rate : 0

        // "SpeechTranscriber" adalah model Apple yang lebih akurat, tapi di macOS 26 belum punya
        // bahasa Indonesia; "DictationTranscriber" punya. Dipilih otomatis, jadi transkrip ikut
        // membaik begitu Apple menambahkan bahasa Indonesia ke model yang lebih baru.
        let module: any SpeechModule
        let engine: String
        let collect: @Sendable () async throws -> [TranscriptSegment]
        if SpeechTranscriber.isAvailable,
           let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted), isIndonesian(locale) {
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                                attributeOptions: [.audioTimeRange])
            module = transcriber
            engine = "SpeechTranscriber"
            collect = {
                try await gather(transcriber.results, duration: duration, onProgress: onProgress) { $0.text }
            }
        } else if let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted),
                  isIndonesian(locale) {
            // Preset untuk audio panjang: tanda baca otomatis + cap waktu per kata.
            let transcriber = DictationTranscriber(locale: locale, preset: .timeIndexedLongDictation)
            module = transcriber
            engine = "DictationTranscriber"
            collect = {
                try await gather(transcriber.results, duration: duration, onProgress: onProgress) { $0.text }
            }
        } else {
            throw Failure.languageUnavailable
        }

        // Pemakaian pertama: macOS mengunduh model bahasanya (sekali saja, setelah itu offline).
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
        try Task.checkCancellation()

        let analyzer = SpeechAnalyzer(modules: [module], options: analyzerOptions())
        onProgress(0)
        // Pembaca hasil harus sudah berjalan sebelum analisis dimulai, kalau tidak hasilnya hilang.
        let consumer = Task(priority: .utility) { try await collect() }
        do {
            let segments: [TranscriptSegment] = try await withTaskCancellationHandler {
                guard let last = try await analyzer.analyzeSequence(from: file) else {
                    // Tidak ada sampel audio sama sekali.
                    await analyzer.cancelAndFinishNow()
                    consumer.cancel()
                    return []
                }
                try await analyzer.finalizeAndFinish(through: last)
                return try await consumer.value
            } onCancel: {
                consumer.cancel()
                Task { await analyzer.cancelAndFinishNow() }
            }
            try Task.checkCancellation()
            return Transcript(language: language, engine: engine, created: Date(), segments: segments)
        } catch {
            consumer.cancel()
            Task { await analyzer.cancelAndFinishNow() }
            throw error
        }
    }

    /// Prioritas rendah supaya tidak berebut CPU dengan perekaman; model dilepas begitu selesai.
    @available(macOS 26.0, *)
    private static func analyzerOptions() -> SpeechAnalyzer.Options {
        if #available(macOS 27.0, *) {
            // Dua sesi dengan bahasa & pengaturan sama berbagi satu model, jadi aman berjalan bersamaan
            // walau batas bawaan sistem lebih konservatif. Jumlahnya tetap dibatasi antrean Memoir.
            return SpeechAnalyzer.Options(priority: .utility, modelRetention: .whileInUse,
                                          ignoresResourceLimits: true)
        }
        return SpeechAnalyzer.Options(priority: .utility, modelRetention: .whileInUse)
    }

    /// Mengumpulkan hasil final dari modul apa pun, sambil melaporkan kemajuan.
    @available(macOS 26.0, *)
    private static func gather<Results: AsyncSequence>(
        _ results: Results,
        duration: Double,
        onProgress: @Sendable (Double) -> Void,
        text: (Results.Element) -> AttributedString
    ) async throws -> [TranscriptSegment] where Results.Element: SpeechModuleResult {
        var builder = SegmentBuilder()
        var reported = 0.0
        for try await result in results {
            guard result.isFinal else { continue }
            builder.add(text(result), range: result.range)

            let done = result.resultsFinalizationTime.seconds
            guard duration > 0, done.isFinite else { continue }
            let progress = min(max(done / duration, 0), 0.99)
            // UI cukup diberi tahu tiap kemajuan 1%, bukan tiap kata.
            if progress - reported >= 0.01 {
                reported = progress
                onProgress(progress)
            }
        }
        return builder.finish()
    }

    private static func isIndonesian(_ locale: Locale) -> Bool {
        let id = locale.identifier.lowercased()
        return id == "id" || id.hasPrefix("id_") || id.hasPrefix("id-")
    }
}
