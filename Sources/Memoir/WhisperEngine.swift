import AVFoundation
import CryptoKit
import Foundation
import whisper

// MARK: - Spesifikasi model Whisper

enum WhisperModelSpec {
    static let engineName = "whisper-large-v3-turbo-q5_0"
    static let language = "id"
    static let fileName = "ggml-large-v3-turbo-q5_0.bin"
    static let expectedBytes: Int64 = 574_041_195
    static let expectedSHA256 = "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"
    static let downloadURL = URL(
        string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo-q5_0.bin"
    )!

    static var modelsDir: URL {
        BridgeConfig.supportDir.appendingPathComponent("Models", isDirectory: true)
    }

    static var modelURL: URL {
        modelsDir.appendingPathComponent(fileName)
    }

    static var partURL: URL {
        modelsDir.appendingPathComponent(fileName + ".part")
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
            return "Rekaman ini tidak punya track suara."
        case .unreadable(let detail):
            return "Suara rekaman tidak bisa dibaca (\(detail))."
        case .insufficientDiskSpace:
            return "Ruang penyimpanan tidak cukup untuk mengunduh model Whisper (±600 MB)."
        case .downloadFailed(let detail):
            return "Gagal mengunduh model Whisper (\(detail))."
        case .corruptedModel:
            return "File model Whisper rusak atau tidak cocok checksum-nya. Coba ulangi."
        case .engineInitFailed:
            return "Gagal memuat mesin Whisper large-v3-turbo."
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
        let modelURL = try await WhisperModelStore.shared.ensureModel { progress in
            onStage(.downloading(progress))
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
                pcmFileURL: pcm.fileURL,
                totalSamples: pcm.sampleCount
            ) { progress in
                onStage(.running(progress))
            }
        } catch WhisperFailure.engineInitFailed {
            // Model di disk mungkin rusak; hapus supaya percobaan berikut mengunduh ulang bersih.
            await WhisperModelStore.shared.invalidateModel()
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

// MARK: - Penyimpanan & pengunduh model (single-flight)

private actor WhisperModelStore {
    static let shared = WhisperModelStore()

    private var activeTask: Task<URL, Error>?
    private var subscribers: [UUID: @Sendable (Double) -> Void] = [:]
    private var lastProgress: Double = 0
    private var activeDownload: ModelDownloadDelegate?

    func ensureModel(onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let dest = WhisperModelSpec.modelURL
        if Self.isValidModelFile(dest) { return dest }

        let subID = UUID()
        subscribers[subID] = onProgress
        if lastProgress > 0 { onProgress(lastProgress) }

        let task: Task<URL, Error>
        if let existing = activeTask {
            task = existing
        } else {
            lastProgress = 0
            let created = Task {
                try await self.performDownload()
            }
            activeTask = created
            task = created
        }

        return try await withTaskCancellationHandler {
            let url = try await task.value
            self.subscribers[subID] = nil
            return url
        } onCancel: {
            Task { await self.unsubscribe(subID) }
        }
    }

    func invalidateModel() {
        try? FileManager.default.removeItem(at: WhisperModelSpec.modelURL)
    }

    private func unsubscribe(_ id: UUID) {
        subscribers[id] = nil
        if subscribers.isEmpty {
            activeDownload?.cancel()
            activeTask?.cancel()
        }
    }

    private func broadcast(_ progress: Double) {
        let clamped = min(max(progress, 0), 1)
        guard clamped >= lastProgress else { return }
        lastProgress = clamped
        for callback in subscribers.values {
            callback(clamped)
        }
    }

    private func performDownload() async throws -> URL {
        defer {
            activeTask = nil
            activeDownload = nil
            lastProgress = 0
        }

        let fm = FileManager.default
        let dir = WhisperModelSpec.modelsDir
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        if let values = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let free = values.volumeAvailableCapacityForImportantUsage,
           free < WhisperModelSpec.expectedBytes + 128_000_000 {
            throw WhisperFailure.insufficientDiskSpace
        }

        let part = WhisperModelSpec.partURL
        try? fm.removeItem(at: part)

        let delegate = ModelDownloadDelegate { [weak self] progress in
            Task { await self?.broadcast(progress) }
        }
        activeDownload = delegate

        let tempFile: URL
        do {
            tempFile = try await delegate.download(from: WhisperModelSpec.downloadURL)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw WhisperFailure.downloadFailed(error.localizedDescription)
        }

        defer { try? fm.removeItem(at: tempFile) }
        try Task.checkCancellation()

        try fm.moveItem(at: tempFile, to: part)
        let ok = try Self.verifyFile(part, expectedBytes: WhisperModelSpec.expectedBytes,
                                     expectedSHA256: WhisperModelSpec.expectedSHA256)
        guard ok else {
            try? fm.removeItem(at: part)
            throw WhisperFailure.corruptedModel
        }

        let dest = WhisperModelSpec.modelURL
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: part, to: dest)
        return dest
    }

    private static func isValidModelFile(_ url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else { return false }
        return size.int64Value == WhisperModelSpec.expectedBytes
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
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var cancelled = false

    init(onProgress: @escaping @Sendable (Double) -> Void) {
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
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : WhisperModelSpec.expectedBytes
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
            throw WhisperFailure.unreadable("format suara tidak didukung")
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
                throw WhisperFailure.unreadable("gagal menyalin buffer audio")
            }
            let byteCount = Int(frames) * MemoryLayout<Float>.stride
            try handle.write(contentsOf: UnsafeRawBufferPointer(start: ptr, count: byteCount))
            totalSamples += Int(frames)
        }

        if reader.status == .failed {
            throw reader.error ?? WhisperFailure.unreadable("pembacaan terhenti")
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
        pcmFileURL: URL,
        totalSamples: Int,
        flag: CancellationFlag,
        onProgress: @escaping @Sendable (Double) -> Void
    ) throws -> [TranscriptSegment] {
        guard let state = whisper_init_state(ctx) else {
            throw WhisperFailure.engineInitFailed
        }
        defer { whisper_free_state(state) }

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
        samples: [Float],
        offsetSeconds: Double,
        flag: CancellationFlag,
        chunkStartFrac: Double,
        chunkSpan: Double,
        onProgress: @escaping @Sendable (Double) -> Void,
        builder: inout SegmentBuilder
    ) throws {
        var params = whisper_full_default_params(WHISPER_SAMPLING_BEAM_SEARCH)
        params.beam_search.beam_size = 5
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

        let rc: Int32 = withExtendedLifetime((flag, progressCtx)) {
            WhisperModelSpec.language.withCString { langPtr in
                params.language = langPtr
                return samples.withUnsafeBufferPointer { buf in
                    guard let base = buf.baseAddress else { return 0 }
                    return whisper_full_with_state(ctx, state, params, base, Int32(buf.count))
                }
            }
        }

        if flag.isCancelled { throw CancellationError() }
        guard rc == 0 else {
            throw WhisperFailure.unreadable("kode whisper \(rc)")
        }

        let nSegments = whisper_full_n_segments_from_state(state)
        for i in 0..<nSegments {
            let t0 = Double(whisper_full_get_segment_t0_from_state(state, i)) * 0.01
            let t1 = Double(whisper_full_get_segment_t1_from_state(state, i)) * 0.01
            guard let cText = whisper_full_get_segment_text_from_state(state, i) else { continue }
            let text = String(cString: cText)
            builder.add(start: offsetSeconds + t0, end: offsetSeconds + t1, rawText: text)
        }
    }
}
