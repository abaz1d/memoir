import AVFoundation
import CryptoKit
import Foundation
import whisper

// MARK: - Spesifikasi model Whisper

/// Satu file model yang diunduh sekali lalu dipakai offline (diverifikasi ukuran + SHA-256).
struct ModelAsset: Sendable, Hashable {
    let fileName: String
    let bytes: Int64
    let sha256: String
    let url: URL

    var fileURL: URL { WhisperModelSpec.modelsDir.appendingPathComponent(fileName) }
    var partURL: URL { WhisperModelSpec.modelsDir.appendingPathComponent(fileName + ".part") }
}

enum WhisperModelSpec {
    static let engineName = "whisper-large-v3-turbo-q8_0"
    static let language = "id"
    /// Konteks awal untuk dekoder: mengarahkan ejaan baku, tanda baca, dan istilah Inggris yang
    /// lazim di rapat berbahasa Indonesia supaya tidak "diindonesiakan" atau salah eja.
    static let basePrompt = "Berikut transkrip rapat dalam bahasa Indonesia baku dengan tanda baca lengkap. "
        + "Istilah teknis tetap dalam bahasa Inggris, misalnya meeting, deadline, update, deploy, "
        + "backend, frontend, database, server, testing, dan release."

    /// Daftar nama/istilah buatan pengguna (Pengaturan → Transkrip), disimpan di UserDefaults.
    static let vocabularyKey = "memoir.transcriptVocabulary"
    /// Batas panjang daftar: prompt Whisper hanya muat ±224 token, sisanya terbuang percuma.
    static let maxVocabularyCharacters = 300

    static var initialPrompt: String {
        prompt(vocabulary: Prefs.string(vocabularyKey) ?? "")
    }

    static func prompt(vocabulary: String) -> String {
        let cleaned = vocabulary
            .components(separatedBy: CharacterSet(charactersIn: ",;\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        guard !cleaned.isEmpty else { return basePrompt }
        return basePrompt + " Nama dan istilah yang sering disebut: " + String(cleaned.prefix(maxVocabularyCharacters)) + "."
    }

    /// large-v3-turbo terkuantisasi 8-bit: hampir setara model penuh, lebih akurat daripada q5_0.
    static let model = ModelAsset(
        fileName: "ggml-large-v3-turbo-q8_0.bin",
        bytes: 874_188_075,
        sha256: "317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1",
        url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo-q8_0.bin")!
    )

    /// Silero VAD v6.2.0 (±0,9 MB): memilah bagian berisi ucapan sebelum masuk Whisper.
    static let vad = ModelAsset(
        fileName: "ggml-silero-v6.2.0.bin",
        bytes: 885_098,
        sha256: "2aa269b785eeb53a82983a20501ddf7c1d9c48e33ab63a41391ac6c9f7fb6987",
        url: URL(string: "https://huggingface.co/ggml-org/whisper-vad/resolve/9ffd54a1e1ee413ddf265af9913beaf518d1639b/ggml-silero-v6.2.0.bin")!
    )

    /// Model lama yang sudah tidak dipakai; dihapus setelah model baru siap supaya disk tidak terbuang.
    static let retiredFiles = ["ggml-large-v3-turbo-q5_0.bin", "ggml-large-v3-turbo-q5_0.bin.part"]

    /// Mode cepat (greedy, ±2x lebih cepat, akurasi sedikit turun),
    /// diatur dari Pengaturan → Transkrip (Akurat / Cepat).
    static var fastMode: Bool { Prefs.bool("memoir.transcriptFast") }

    static var modelsDir: URL {
        BridgeConfig.supportDir.appendingPathComponent("Models", isDirectory: true)
    }
}

// MARK: - Error

enum WhisperFailure: LocalizedError {
    case noAudio
    case unreadable(String)
    case insufficientDiskSpace
    case downloadFailed(String)
    case corruptedModel
    case engineInitFailed

    var errorDescription: String? {
        switch self {
        case .noAudio:
            return L10n.whisperNoAudioTrack
        case .unreadable(let detail):
            return L10n.whisperUnreadable(detail)
        case .insufficientDiskSpace:
            return L10n.whisperInsufficientDisk
        case .downloadFailed(let detail):
            return L10n.whisperDownloadFailed(detail)
        case .corruptedModel:
            return L10n.whisperCorruptModel
        case .engineInitFailed:
            return L10n.whisperInitFailed
        }
    }
}

// MARK: - Antarmuka utama transkrip

/// Mesin transkrip ucapan -> teks bahasa Indonesia berbasis whisper.cpp (large-v3-turbo Q5_0)
/// yang berjalan penuh di perangkat lewat Metal GPU / Accelerate tanpa koneksi internet setelah model terunduh.
enum WhisperEngine {
    static func transcribe(
        _ url: URL,
        onStage: @escaping @Sendable (TranscriptStage) -> Void
    ) async throws -> Transcript {
        let modelURL = try await WhisperModelStore.shared.ensure(WhisperModelSpec.model) { progress in
            onStage(.downloading(progress))
        }
        try Task.checkCancellation()
        // VAD bersifat tambahan: kalau gagal diunduh/dimuat, transkrip tetap jalan tanpa VAD.
        var vadURL: URL?
        do {
            vadURL = try await WhisperModelStore.shared.ensure(WhisperModelSpec.vad) { _ in }
        } catch where !Task.isCancelled {
            Log.transcript.error("model VAD tidak tersedia, lanjut tanpa VAD: \(error.localizedDescription, privacy: .public)")
        } catch {
            // Dibatalkan: ditangani oleh checkCancellation di bawah.
        }
        try Task.checkCancellation()

        onStage(.preparing)
        let pcm = try await AudioPCMExtractor.extract(url)
        defer { try? FileManager.default.removeItem(at: pcm.fileURL) }
        try Task.checkCancellation()

        if pcm.sampleCount < AudioChunker.minProcessableSamples {
            return Transcript(language: WhisperModelSpec.language,
                              engine: WhisperModelSpec.engineName,
                              created: Date(),
                              segments: [])
        }

        onStage(.running(0))
        let segments: [TranscriptSegment]
        do {
            segments = try await WhisperRuntime.shared.transcribe(
                modelURL: modelURL,
                vadURL: vadURL,
                fastMode: WhisperModelSpec.fastMode,
                pcmFileURL: pcm.fileURL,
                totalSamples: pcm.sampleCount
            ) { progress in
                onStage(.running(progress))
            }
        } catch WhisperFailure.engineInitFailed {
            // Model di disk mungkin rusak; hapus supaya percobaan berikut mengunduh ulang bersih.
            await WhisperModelStore.shared.invalidate(WhisperModelSpec.model)
            throw WhisperFailure.corruptedModel
        }

        return Transcript(language: WhisperModelSpec.language,
                          engine: WhisperModelSpec.engineName,
                          created: Date(),
                          segments: segments)
    }

    static func describe(_ error: Error) -> String {
        if let failure = error as? WhisperFailure, let text = failure.errorDescription {
            return text
        }
        return error.localizedDescription
    }
}

// MARK: - Penyimpanan & pengunduh model (single-flight per file)

private actor WhisperModelStore {
    static let shared = WhisperModelStore()

    private var activeTasks: [String: Task<URL, Error>] = [:]
    private var subscribers: [String: [UUID: @Sendable (Double) -> Void]] = [:]
    private var lastProgress: [String: Double] = [:]
    private var activeDownloads: [String: ModelDownloadDelegate] = [:]

    func ensure(_ asset: ModelAsset, onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let key = asset.fileName
        if Self.isValidModelFile(asset) {
            if asset == WhisperModelSpec.model { removeRetiredFiles() }
            return asset.fileURL
        }

        let subID = UUID()
        subscribers[key, default: [:]][subID] = onProgress
        if let last = lastProgress[key], last > 0 { onProgress(last) }

        let task: Task<URL, Error>
        if let existing = activeTasks[key] {
            task = existing
        } else {
            lastProgress[key] = 0
            let created = Task { try await self.performDownload(asset) }
            activeTasks[key] = created
            task = created
        }

        return try await withTaskCancellationHandler {
            let url = try await task.value
            self.subscribers[key]?[subID] = nil
            if asset == WhisperModelSpec.model { self.removeRetiredFiles() }
            return url
        } onCancel: {
            Task { await self.unsubscribe(subID, key: key) }
        }
    }

    func invalidate(_ asset: ModelAsset) {
        try? FileManager.default.removeItem(at: asset.fileURL)
    }

    private func removeRetiredFiles() {
        for name in WhisperModelSpec.retiredFiles {
            try? FileManager.default.removeItem(at: WhisperModelSpec.modelsDir.appendingPathComponent(name))
        }
    }

    private func unsubscribe(_ id: UUID, key: String) {
        subscribers[key]?[id] = nil
        if subscribers[key]?.isEmpty ?? true {
            activeDownloads[key]?.cancel()
            activeTasks[key]?.cancel()
        }
    }

    private func broadcast(_ progress: Double, key: String) {
        let clamped = min(max(progress, 0), 1)
        guard clamped >= (lastProgress[key] ?? 0) else { return }
        lastProgress[key] = clamped
        for callback in (subscribers[key] ?? [:]).values {
            callback(clamped)
        }
    }

    private func performDownload(_ asset: ModelAsset) async throws -> URL {
        let key = asset.fileName
        defer {
            activeTasks[key] = nil
            activeDownloads[key] = nil
            lastProgress[key] = nil
        }

        let fm = FileManager.default
        let dir = WhisperModelSpec.modelsDir
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        if let values = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let free = values.volumeAvailableCapacityForImportantUsage,
           free < asset.bytes + 128_000_000 {
            throw WhisperFailure.insufficientDiskSpace
        }

        let part = asset.partURL
        try? fm.removeItem(at: part)

        let delegate = ModelDownloadDelegate(expectedBytes: asset.bytes) { [weak self] progress in
            Task { await self?.broadcast(progress, key: key) }
        }
        activeDownloads[key] = delegate

        let tempFile: URL
        do {
            tempFile = try await delegate.download(from: asset.url)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw WhisperFailure.downloadFailed(error.localizedDescription)
        }

        defer { try? fm.removeItem(at: tempFile) }
        try Task.checkCancellation()

        try fm.moveItem(at: tempFile, to: part)
        let ok = try Self.verifyFile(part, expectedBytes: asset.bytes, expectedSHA256: asset.sha256)
        guard ok else {
            try? fm.removeItem(at: part)
            throw WhisperFailure.corruptedModel
        }

        let dest = asset.fileURL
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: part, to: dest)
        return dest
    }

    private static func isValidModelFile(_ asset: ModelAsset) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: asset.fileURL.path),
              let size = attrs[.size] as? NSNumber else { return false }
        return size.int64Value == asset.bytes
    }

    private static func verifyFile(_ url: URL, expectedBytes: Int64, expectedSHA256: String) throws -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber,
              size.int64Value == expectedBytes else {
            return false
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let chunk = try handle.read(upToCount: 4 * 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return digest == expectedSHA256
    }
}

/// Delegate `URLSession` untuk melaporkan kemajuan unduhan byte-demi-byte secara langsung.
private final class ModelDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private let expectedBytes: Int64
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var cancelled = false

    init(expectedBytes: Int64, onProgress: @escaping @Sendable (Double) -> Void) {
        self.expectedBytes = expectedBytes
        self.onProgress = onProgress
    }

    func download(from url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            lock.lock()
            if cancelled {
                lock.unlock()
                cont.resume(throwing: CancellationError())
                return
            }
            continuation = cont
            let cfg = URLSessionConfiguration.default
            cfg.waitsForConnectivity = true
            cfg.timeoutIntervalForRequest = 60
            cfg.timeoutIntervalForResource = 60 * 60
            let session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
            self.session = session
            let task = session.downloadTask(with: url)
            self.task = task
            lock.unlock()
            task.resume()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = self.task
        let session = self.session
        lock.unlock()
        task?.cancel()
        session?.invalidateAndCancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedBytes
        guard total > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(total))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // URLSession menghapus `location` segera setelah method ini kembali, jadi pindahkan dulu.
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            finish(with: .failure(WhisperFailure.downloadFailed("HTTP \(http.statusCode)")))
            return
        }
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("whisper-dl-\(UUID().uuidString).bin")
        do {
            try FileManager.default.moveItem(at: location, to: copy)
            finish(with: .success(copy))
        } catch {
            finish(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled {
            finish(with: .failure(CancellationError()))
        } else {
            finish(with: .failure(error))
        }
    }

    private func finish(with result: Result<URL, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        let session = self.session
        self.session = nil
        self.task = nil
        lock.unlock()

        session?.finishTasksAndInvalidate()
        switch result {
        case .success(let url): cont?.resume(returning: url)
        case .failure(let err): cont?.resume(throwing: err)
        }
    }
}

// MARK: - Dekoder audio 16 kHz mono Float32

private enum AudioPCMExtractor {
    static let sampleRate = 16_000

    struct Output {
        let fileURL: URL
        let sampleCount: Int
    }

    /// Campur seluruh track suara dari rekaman menjadi aliran Float32 16 kHz mono di file sementara.
    /// Pemakaian RAM tetap kecil meski durasi rekaman berjam-jam.
    static func extract(_ url: URL) async throws -> Output {
        let asset = AVURLAsset(url: url)
        let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        guard !tracks.isEmpty else { throw WhisperFailure.noAudio }

        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("memoir-pcm-\(UUID().uuidString).f32")
        do {
            let count = try decodeMixedPCM(asset: asset, tracks: tracks, to: temp)
            return Output(fileURL: temp, sampleCount: count)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            if error is CancellationError || error is WhisperFailure { throw error }
            throw WhisperFailure.unreadable(error.localizedDescription)
        }
    }

    private static func decodeMixedPCM(asset: AVURLAsset, tracks: [AVAssetTrack], to dest: URL) throws -> Int {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Double(sampleRate),
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw WhisperFailure.unreadable(L10n.whisperUnsupportedAudioFormat)
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? WhisperFailure.noAudio
        }

        FileManager.default.createFile(atPath: dest.path, contents: nil)
        let handle = try FileHandle(forWritingTo: dest)
        defer { try? handle.close() }

        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: Double(sampleRate),
                                         channels: 1,
                                         interleaved: false) else {
            throw WhisperFailure.noAudio
        }

        var totalSamples = 0
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
            guard frames > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { continue }
            buffer.frameLength = frames
            let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
            guard status == noErr, let ptr = buffer.floatChannelData?[0] else {
                throw WhisperFailure.unreadable(L10n.whisperBufferCopyFailed)
            }
            let byteCount = Int(frames) * MemoryLayout<Float>.stride
            try handle.write(contentsOf: UnsafeRawBufferPointer(start: ptr, count: byteCount))
            totalSamples += Int(frames)
        }

        if reader.status == .failed {
            throw reader.error ?? WhisperFailure.unreadable(L10n.whisperReaderStopped)
        }
        return totalSamples
    }
}

// MARK: - Pembagi potongan adaptif & deteksi hening

private enum AudioChunker {
    static let sampleRate = AudioPCMExtractor.sampleRate
    static let minProcessableSamples = sampleRate / 10 // 100 ms (batas bawah whisper.cpp)

    private static let targetChunkSamples = 30 * sampleRate
    private static let searchRadiusSamples = 4 * sampleRate
    private static let minTailSamples = 3 * sampleRate
    private static let windowSamples = sampleRate / 10 // jendela RMS 100 ms
    private static let silenceRMSThreshold: Float = 0.0018 // ~ -55 dB

    struct Chunk {
        let startSample: Int
        let endSample: Int
        let samples: [Float]
        var isSilent: Bool
    }

    static func nextChunk(from handle: FileHandle, startSample: Int, totalSamples: Int) throws -> Chunk? {
        guard startSample < totalSamples else { return nil }
        let remaining = totalSamples - startSample

        let endSample: Int
        if remaining <= targetChunkSamples + minTailSamples {
            endSample = totalSamples
        } else {
            let target = startSample + targetChunkSamples
            let searchStart = max(startSample + sampleRate * 10, target - searchRadiusSamples)
            let searchEnd = min(totalSamples - minTailSamples, target + searchRadiusSamples)
            endSample = try findQuietestBoundary(handle: handle, from: searchStart, to: searchEnd, fallback: target)
        }

        let samples = try readSamples(handle: handle, startSample: startSample, count: endSample - startSample)
        let silent = samples.count < minProcessableSamples || maxWindowRMS(samples) < silenceRMSThreshold
        return Chunk(startSample: startSample, endSample: endSample, samples: samples, isSilent: silent)
    }

    private static func findQuietestBoundary(handle: FileHandle, from: Int, to: Int, fallback: Int) throws -> Int {
        guard to - from >= windowSamples else { return fallback }
        let region = try readSamples(handle: handle, startSample: from, count: to - from)
        guard region.count >= windowSamples else { return fallback }

        var bestOffset = fallback - from
        var bestEnergy = Float.greatestFiniteMagnitude
        var idx = 0
        while idx + windowSamples <= region.count {
            let energy = meanSquare(region, offset: idx, count: windowSamples)
            if energy < bestEnergy {
                bestEnergy = energy
                bestOffset = idx + windowSamples / 2
            }
            idx += windowSamples / 2
        }
        return from + bestOffset
    }

    private static func readSamples(handle: FileHandle, startSample: Int, count: Int) throws -> [Float] {
        guard count > 0 else { return [] }
        let stride = MemoryLayout<Float>.stride
        try handle.seek(toOffset: UInt64(startSample * stride))
        let data = try handle.read(upToCount: count * stride) ?? Data()
        let readCount = data.count / stride
        var out = [Float](repeating: 0, count: readCount)
        _ = out.withUnsafeMutableBytes { dst in
            data.prefix(readCount * stride).copyBytes(to: dst)
        }
        return out
    }

    /// Samakan level suara sebelum masuk Whisper: buang offset DC lalu naikkan/turunkan gain supaya
    /// bagian ucapan terkeras berada di sekitar -20 dBFS. Rekaman yang terlalu pelan (mic jauh,
    /// volume meeting kecil) adalah penyebab umum kata hilang atau salah dengar.
    static func conditioned(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty else { return samples }
        var mean: Float = 0
        for v in samples { mean += v }
        mean /= Float(samples.count)

        var peak: Float = 0
        for v in samples { peak = max(peak, abs(v - mean)) }
        let loudest = maxWindowRMS(samples)
        guard peak > 0, loudest > 0 else { return samples }

        // Penguatan dibatasi 12x (±21 dB) supaya derau tidak ikut terangkat berlebihan,
        // dan tidak pernah sampai clipping.
        let gain = min(0.1 / loudest, 0.95 / peak, 12)
        if abs(mean) < 1e-4, gain > 0.87, gain < 1.15 { return samples }
        return samples.map { ($0 - mean) * gain }
    }

    private static func maxWindowRMS(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let step = min(windowSamples, samples.count)
        var maxMS: Float = 0
        var idx = 0
        while idx < samples.count {
            let len = min(step, samples.count - idx)
            let ms = meanSquare(samples, offset: idx, count: len)
            if ms > maxMS { maxMS = ms }
            idx += step
        }
        return sqrtf(maxMS)
    }

    private static func meanSquare(_ samples: [Float], offset: Int, count: Int) -> Float {
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for i in offset..<(offset + count) {
            let v = samples[i]
            sum += v * v
        }
        return sum / Float(count)
    }
}

// MARK: - VAD (Silero): ambil bagian berisi ucapan saja

/// Hasil VAD untuk satu potongan: audio yang hanya berisi ucapan (disambung dengan jeda pendek)
/// beserta peta waktu untuk mengembalikan cap waktu Whisper ke posisi aslinya di rekaman.
private struct SpeechPlan {
    struct Span {
        let processedStart: Double
        let originalStart: Double
        let duration: Double
    }

    let samples: [Float]
    let spans: [Span]

    /// Detik pada audio hasil VAD -> detik pada potongan asli.
    func originalTime(_ processed: Double) -> Double {
        guard let span = spans.last(where: { $0.processedStart <= processed }) ?? spans.first else {
            return processed
        }
        let inside = min(max(processed - span.processedStart, 0), span.duration)
        return span.originalStart + inside
    }
}

private enum VoiceActivity {
    enum Result {
        /// Tidak ada ucapan sama sekali: potongan dilewati (tidak ada teks karangan dari hening).
        case silent
        /// Ada ucapan; pakai audio yang sudah dipangkas.
        case speech(SpeechPlan)
        /// Hampir seluruh potongan berisi ucapan, atau VAD gagal: pakai potongan apa adanya.
        case unchanged
    }

    private static let sampleRate = Double(AudioPCMExtractor.sampleRate)
    /// Jeda hening yang disisipkan di antara dua bagian ucapan supaya Whisper tetap memisahkan kalimat.
    private static let joinGapSeconds = 0.3

    static func plan(_ vctx: OpaquePointer, samples: [Float]) -> Result {
        var params = whisper_vad_default_params()
        params.threshold = 0.45
        params.min_speech_duration_ms = 250
        // Jeda antarkata/antarkalimat yang wajar tidak dianggap akhir ucapan.
        params.min_silence_duration_ms = 600
        params.speech_pad_ms = 250

        let found: OpaquePointer? = samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return nil }
            return whisper_vad_segments_from_samples(vctx, params, base, Int32(buf.count))
        }
        guard let found else { return .unchanged }
        defer { whisper_vad_free_segments(found) }

        let count = Int(whisper_vad_segments_n_segments(found))
        guard count > 0 else { return .silent }

        var ranges: [(start: Int, end: Int)] = []
        for i in 0..<count {
            // Nilai dari VAD dalam centidetik.
            let t0 = Double(whisper_vad_segments_get_segment_t0(found, Int32(i))) / 100
            let t1 = Double(whisper_vad_segments_get_segment_t1(found, Int32(i))) / 100
            let start = min(max(Int(t0 * sampleRate), 0), samples.count)
            let end = min(max(Int(t1 * sampleRate), start), samples.count)
            guard end > start else { continue }
            if let last = ranges.last, start <= last.end {
                ranges[ranges.count - 1].end = max(last.end, end)
            } else {
                ranges.append((start: start, end: end))
            }
        }
        guard !ranges.isEmpty else { return .silent }

        let speechSamples = ranges.reduce(0) { $0 + ($1.end - $1.start) }
        if Double(speechSamples) >= Double(samples.count) * 0.9 { return .unchanged }

        let gap = Int(joinGapSeconds * sampleRate)
        var joined: [Float] = []
        joined.reserveCapacity(speechSamples + gap * ranges.count)
        var spans: [SpeechPlan.Span] = []
        for (index, range) in ranges.enumerated() {
            if index > 0 { joined.append(contentsOf: repeatElement(0, count: gap)) }
            spans.append(SpeechPlan.Span(processedStart: Double(joined.count) / sampleRate,
                                         originalStart: Double(range.start) / sampleRate,
                                         duration: Double(range.end - range.start) / sampleRate))
            joined.append(contentsOf: samples[range.start..<range.end])
        }
        return .speech(SpeechPlan(samples: joined, spans: spans))
    }
}

// MARK: - Runtime bersama Whisper (1 konteks model, antrean GPU serial)

private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var lastReported = -1

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        let v = cancelled
        lock.unlock()
        return v
    }

    func advanceProgress(to value: Double) -> Double? {
        let pct = Int(min(max(value, 0), 1) * 100)
        lock.lock()
        defer { lock.unlock() }
        guard pct > lastReported else { return nil }
        lastReported = pct
        return Double(pct) / 100.0
    }
}

private final class ProgressContext: @unchecked Sendable {
    let flag: CancellationFlag
    let chunkStart: Double
    let chunkSpan: Double
    let onProgress: @Sendable (Double) -> Void

    init(flag: CancellationFlag, chunkStart: Double, chunkSpan: Double,
         onProgress: @escaping @Sendable (Double) -> Void) {
        self.flag = flag
        self.chunkStart = chunkStart
        self.chunkSpan = chunkSpan
        self.onProgress = onProgress
    }
}

private actor WhisperRuntime {
    static let shared = WhisperRuntime()

    private var ctx: OpaquePointer?
    private var loadedURL: URL?
    private var unloadTask: Task<Void, Never>?

    private var busy = false
    private var waiters: [(id: UUID, cont: CheckedContinuation<Void, Error>)] = []
    private var cancelledWaiters: Set<UUID> = []
    private let workerQueue = DispatchQueue(label: "memoir.whisper.runtime", qos: .utility)

    func transcribe(
        modelURL: URL,
        vadURL: URL?,
        fastMode: Bool,
        pcmFileURL: URL,
        totalSamples: Int,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> [TranscriptSegment] {
        unloadTask?.cancel()
        unloadTask = nil

        try await acquireSlot()
        defer { releaseSlot() }
        try Task.checkCancellation()

        let contextPtr = try ensureContext(modelURL: modelURL)
        let boxVal = UInt(bitPattern: contextPtr)
        let flag = CancellationFlag()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                workerQueue.async {
                    do {
                        let ptr = OpaquePointer(bitPattern: boxVal)!
                        let segments = try Self.runChunks(
                            ctx: ptr,
                            vadURL: vadURL,
                            fastMode: fastMode,
                            pcmFileURL: pcmFileURL,
                            totalSamples: totalSamples,
                            flag: flag,
                            onProgress: onProgress
                        )
                        cont.resume(returning: segments)
                    } catch {
                        cont.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            flag.cancel()
        }
    }

    private func ensureContext(modelURL: URL) throws -> OpaquePointer {
        if let ctx, loadedURL == modelURL { return ctx }
        if let old = ctx {
            whisper_free(old)
            ctx = nil
            loadedURL = nil
        }

        var cparams = whisper_context_default_params()
        cparams.use_gpu = true
        cparams.flash_attn = true

        guard let created = modelURL.path.withCString({ path in
            whisper_init_from_file_with_params_no_state(path, cparams)
        }) else {
            throw WhisperFailure.engineInitFailed
        }
        ctx = created
        loadedURL = modelURL
        return created
    }

    private func acquireSlot() async throws {
        if !busy {
            busy = true
            return
        }
        let waiterID = UUID()
        defer { cancelledWaiters.remove(waiterID) }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if Task.isCancelled || cancelledWaiters.remove(waiterID) != nil {
                    cont.resume(throwing: CancellationError())
                } else {
                    waiters.append((waiterID, cont))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(waiterID) }
        }
    }

    private func cancelWaiter(_ id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let waiter = waiters.remove(at: idx)
            waiter.cont.resume(throwing: CancellationError())
        } else {
            cancelledWaiters.insert(id)
        }
    }

    private func releaseSlot() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.cont.resume()
            return
        }
        busy = false
        scheduleIdleUnload()
    }

    private func scheduleIdleUnload() {
        unloadTask?.cancel()
        unloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.unloadIfIdle()
        }
    }

    private func unloadIfIdle() {
        guard !busy, waiters.isEmpty, let ctx else { return }
        whisper_free(ctx)
        self.ctx = nil
        loadedURL = nil
    }

    // MARK: Eksekusi sinkron whisper_full_with_state

    private static func runChunks(
        ctx: OpaquePointer,
        vadURL: URL?,
        fastMode: Bool,
        pcmFileURL: URL,
        totalSamples: Int,
        flag: CancellationFlag,
        onProgress: @escaping @Sendable (Double) -> Void
    ) throws -> [TranscriptSegment] {
        guard let state = whisper_init_state(ctx) else {
            throw WhisperFailure.engineInitFailed
        }
        defer { whisper_free_state(state) }

        // VAD dimuat sekali per transkrip (CPU, ringan) lalu dilepas. Gagal dimuat = jalan tanpa VAD.
        let vctx: OpaquePointer? = vadURL.flatMap { url in
            var vparams = whisper_vad_default_context_params()
            vparams.n_threads = 2
            vparams.use_gpu = false
            return url.path.withCString { whisper_vad_init_from_file_with_params($0, vparams) }
        }
        defer { if let vctx { whisper_vad_free(vctx) } }

        let handle = try FileHandle(forReadingFrom: pcmFileURL)
        defer { try? handle.close() }

        var builder = SegmentBuilder()
        var cursor = 0

        let report: @Sendable (Double) -> Void = { p in
            if let pct = flag.advanceProgress(to: p) { onProgress(pct) }
        }
        report(0)

        while cursor < totalSamples {
            if flag.isCancelled { throw CancellationError() }
            guard let chunk = try AudioChunker.nextChunk(from: handle, startSample: cursor, totalSamples: totalSamples)
            else { break }

            let chunkStartFrac = Double(chunk.startSample) / Double(totalSamples)
            let chunkEndFrac = Double(chunk.endSample) / Double(totalSamples)

            if !chunk.isSilent {
                try decodeChunk(
                    ctx: ctx,
                    state: state,
                    vctx: vctx,
                    fastMode: fastMode,
                    samples: chunk.samples,
                    offsetSeconds: Double(chunk.startSample) / Double(AudioPCMExtractor.sampleRate),
                    flag: flag,
                    chunkStartFrac: chunkStartFrac,
                    chunkSpan: chunkEndFrac - chunkStartFrac,
                    onProgress: report,
                    builder: &builder
                )
            }

            cursor = chunk.endSample
            report(chunkEndFrac)
        }

        report(1.0)
        return builder.finish()
    }

    private static func decodeChunk(
        ctx: OpaquePointer,
        state: OpaquePointer,
        vctx: OpaquePointer?,
        fastMode: Bool,
        samples: [Float],
        offsetSeconds: Double,
        flag: CancellationFlag,
        chunkStartFrac: Double,
        chunkSpan: Double,
        onProgress: @escaping @Sendable (Double) -> Void,
        builder: inout SegmentBuilder
    ) throws {
        var params = whisper_full_default_params(fastMode ? WHISPER_SAMPLING_GREEDY : WHISPER_SAMPLING_BEAM_SEARCH)
        if !fastMode { params.beam_search.beam_size = 5 }
        params.n_threads = Int32(min(4, max(1, ProcessInfo.processInfo.activeProcessorCount)))
        params.translate = false
        params.no_context = false
        params.no_timestamps = false
        params.print_special = false
        params.print_progress = false
        params.print_realtime = false
        params.print_timestamps = false
        params.suppress_blank = true
        params.suppress_nst = true
        params.temperature = 0.0
        params.temperature_inc = 0.2
        params.entropy_thold = 2.4
        params.logprob_thold = -1.0
        params.no_speech_thold = 0.6
        params.carry_initial_prompt = false

        let progressCtx = ProgressContext(flag: flag, chunkStart: chunkStartFrac,
                                          chunkSpan: chunkSpan, onProgress: onProgress)
        let flagRaw = Unmanaged.passUnretained(flag).toOpaque()
        let progressRaw = Unmanaged.passUnretained(progressCtx).toOpaque()

        params.abort_callback = { userData in
            guard let userData else { return false }
            return Unmanaged<CancellationFlag>.fromOpaque(userData).takeUnretainedValue().isCancelled
        }
        params.abort_callback_user_data = flagRaw

        params.progress_callback = { _, _, progress, userData in
            guard let userData else { return }
            let box = Unmanaged<ProgressContext>.fromOpaque(userData).takeUnretainedValue()
            let local = min(max(Double(progress) / 100.0, 0), 1)
            box.onProgress(box.chunkStart + box.chunkSpan * local)
        }
        params.progress_callback_user_data = progressRaw

        let conditioned = AudioChunker.conditioned(samples)
        var plan: SpeechPlan?
        if let vctx {
            switch VoiceActivity.plan(vctx, samples: conditioned) {
            case .silent: return
            case .speech(let found): plan = found
            case .unchanged: break
            }
        }
        let audio = plan?.samples ?? conditioned
        guard audio.count >= AudioChunker.minProcessableSamples else { return }
        let rc: Int32 = withExtendedLifetime((flag, progressCtx)) {
            WhisperModelSpec.language.withCString { langPtr in
                WhisperModelSpec.initialPrompt.withCString { promptPtr in
                    params.language = langPtr
                    params.initial_prompt = promptPtr
                    return audio.withUnsafeBufferPointer { buf in
                        guard let base = buf.baseAddress else { return 0 }
                        return whisper_full_with_state(ctx, state, params, base, Int32(buf.count))
                    }
                }
            }
        }

        if flag.isCancelled { throw CancellationError() }
        guard rc == 0 else {
            throw WhisperFailure.unreadable(L10n.whisperRuntimeCode(rc))
        }

        let nSegments = whisper_full_n_segments_from_state(state)
        for i in 0..<nSegments {
            var t0 = Double(whisper_full_get_segment_t0_from_state(state, i)) * 0.01
            var t1 = Double(whisper_full_get_segment_t1_from_state(state, i)) * 0.01
            if let plan {
                t0 = plan.originalTime(t0)
                t1 = max(plan.originalTime(t1), t0)
            }
            guard let cText = whisper_full_get_segment_text_from_state(state, i) else { continue }
            let text = String(cString: cText)
            let noSpeech = Double(whisper_full_get_segment_no_speech_prob_from_state(state, i))
            builder.add(start: offsetSeconds + t0, end: offsetSeconds + t1, rawText: text,
                        noSpeechProb: noSpeech)
        }
    }
}
