import AVFoundation
import CoreImage
import CoreMedia
import ScreenCaptureKit

enum CaptureSource {
    /// Video layar penuh / satu aplikasi / satu jendela + audionya + mic.
    /// `pointSize` dalam point; dikali `scale` untuk resolusi video.
    case video(SCContentFilter, pointSize: CGSize, scale: CGFloat, includeMic: Bool)
    /// Hanya suara dari sumber (layar = seluruh Mac, aplikasi, atau jendela) + mic, tanpa video.
    case audio(SCContentFilter, includeMic: Bool)
    /// Hanya audio internal Mac.
    case systemAudio
    /// Hanya mikrofon (voice memo); satu atau lebih mic, masing-masing jadi track sendiri.
    case microphones([String])
}

enum CaptureError: LocalizedError {
    case noDisplay, noMicrophone, writerFailed(String)
    var errorDescription: String? {
        switch self {
        case .noDisplay: return "Tidak ada layar yang bisa dipakai untuk menangkap audio."
        case .noMicrophone: return "Mikrofon tidak ditemukan."
        case .writerFailed(let m): return "Gagal menyiapkan file rekaman: \(m)"
        }
    }
}

/// Menangkap video/audio dan menulisnya ke file. Semua penulisan sample terjadi di `queue`.
final class CaptureEngine: NSObject, @unchecked Sendable {
    private let queue = DispatchQueue(label: "memoir.capture", qos: .userInitiated)
    private let lock = NSLock()
    private var muted = false

    private var scStream: SCStream?
    private var micSessions: [AVCaptureSession] = []
    /// Output capture -> track writer-nya. Diisi sebelum sesi mic berjalan.
    private var micInputs: [ObjectIdentifier: AVAssetWriterInput] = [:]
    private var micWriterInputs: [AVAssetWriterInput] = []
    // Jeda: interval waktu (host clock) yang dibuang, lalu timestamp sesudahnya digeser mundur.
    private var pauseIntervals: [(CMTime, CMTime)] = []
    private var pauseStart: CMTime?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var systemInput: AVAssetWriterInput?
    private var sessionStarted = false
    private var waitForVideo = false
    private var stopping = false

    /// Dipanggil bila stream berhenti sendiri (jendela ditutup, izin dicabut, dll).
    var onInterrupted: (() -> Void)?
    /// Level suara 0...1 (puncak semua sumber), dikirim ±30x per detik. Dipanggil dari antrean capture.
    var onLevel: ((Float) -> Void)?
    /// Gambar kecil dari video yang sedang direkam (±4x per detik), untuk PiP. Dari antrean capture.
    var onPreview: ((CGImage) -> Void)?
    /// true = Anda terdeteksi bicara (>1 detik) padahal mic sedang mute; false = sudah berhenti / unmute.
    var onMutedSpeech: ((Bool) -> Void)?
    private var mutedLoudSince: CFAbsoluteTime?
    private var mutedLastLoud: CFAbsoluteTime = 0
    private var mutedSpeechActive = false
    private var previewAt: CFAbsoluteTime = 0
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private var levelPeak: Float = 0
    private var levelSentAt: CFAbsoluteTime = 0

    func setMuted(_ value: Bool) {
        lock.lock(); muted = value; lock.unlock()
    }

    private var isMuted: Bool {
        lock.lock(); defer { lock.unlock() }
        return muted
    }

    func setPaused(_ value: Bool) {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        lock.lock(); defer { lock.unlock() }
        if value, pauseStart == nil {
            pauseStart = now
        } else if !value, let start = pauseStart {
            pauseIntervals.append((start, now))
            pauseStart = nil
        }
    }

    /// nil = sample jatuh di masa jeda (dibuang); selain itu offset yang dikurangkan dari timestamp.
    private func pauseOffset(for pts: CMTime) -> CMTime? {
        lock.lock(); defer { lock.unlock() }
        if let start = pauseStart, pts >= start { return nil }
        var offset = CMTime.zero
        for (start, end) in pauseIntervals {
            if pts >= end { offset = offset + (end - start) }
            else if pts >= start { return nil }
        }
        return offset
    }

    /// Fungsi sinkron: NSLock tidak boleh dipanggil langsung dari konteks async.
    private func resetPauseState() {
        lock.lock(); defer { lock.unlock() }
        pauseIntervals = []
        pauseStart = nil
    }

    // MARK: - Start

    func start(source: CaptureSource, outputURL: URL) async throws {
        try? FileManager.default.removeItem(at: outputURL)
        sessionStarted = false
        stopping = false
        resetPauseState()

        var micDevices: [AVCaptureDevice] = []
        var filter: SCContentFilter?
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2

        let writer: AVAssetWriter
        switch source {
        case .video(let contentFilter, let pointSize, let scale, let includeMic):
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
            let (w, h) = Self.videoSize(for: pointSize, scale: scale)
            config.width = w
            config.height = h
            config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.showsCursor = true
            config.scalesToFit = true
            config.queueDepth = 6
            filter = contentFilter

            let video = AVAssetWriterInput(mediaType: .video, outputSettings: Self.videoSettings(width: w, height: h))
            video.expectsMediaDataInRealTime = true
            writer.add(video)
            videoInput = video
            systemInput = Self.addAudioInput(to: writer, channels: 2, bitrate: 160_000)
            if includeMic, let mic = AVCaptureDevice.default(for: .audio) { micDevices = [mic] }
            waitForVideo = true

        case .audio(let contentFilter, let includeMic):
            // .mov sementara: suara sumber + mic di track terpisah, dicampur PostProcessor jadi .m4a.
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            filter = contentFilter
            videoInput = nil
            systemInput = Self.addAudioInput(to: writer, channels: 2, bitrate: 160_000)
            if includeMic, let mic = AVCaptureDevice.default(for: .audio) { micDevices = [mic] }
            waitForVideo = false

        case .systemAudio:
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { throw CaptureError.noDisplay }
            // Video tetap wajib dikonfigurasi, tapi dibuat sekecil mungkin dan diabaikan.
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            videoInput = nil
            systemInput = Self.addAudioInput(to: writer, channels: 2, bitrate: 160_000)
            waitForVideo = false

        case .microphones(let ids):
            micDevices = ids.compactMap { AVCaptureDevice(uniqueID: $0) }
            guard !micDevices.isEmpty else { throw CaptureError.noMicrophone }
            // .mov sementara: tiap mic satu track, digabung/dipisah oleh PostProcessor.
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
            videoInput = nil
            systemInput = nil
            waitForVideo = false
        }

        micWriterInputs = micDevices.map { _ in Self.addAudioInput(to: writer, channels: 1, bitrate: 96_000) }

        guard writer.startWriting() else {
            throw CaptureError.writerFailed(writer.error?.localizedDescription ?? "unknown")
        }
        self.writer = writer

        do {
            try startMicrophones(micDevices)
            if let filter {
                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
                try await stream.startCapture()
                scStream = stream
            }
        } catch {
            micSessions.forEach { $0.stopRunning() }
            micSessions = []
            writer.cancelWriting()
            self.writer = nil
            throw error
        }
    }

    private func startMicrophones(_ devices: [AVCaptureDevice]) throws {
        micInputs = [:]
        var sessions: [AVCaptureSession] = []
        for (device, writerInput) in zip(devices, micWriterInputs) {
            let input = try AVCaptureDeviceInput(device: device)
            let session = AVCaptureSession()
            guard session.canAddInput(input) else { throw CaptureError.noMicrophone }
            session.addInput(input)

            let output = AVCaptureAudioDataOutput()
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else { throw CaptureError.noMicrophone }
            session.addOutput(output)
            micInputs[ObjectIdentifier(output)] = writerInput
            sessions.append(session)
        }
        micSessions = sessions
        sessions.forEach { $0.startRunning() }
    }

    // MARK: - Stop

    /// Menghentikan rekaman. Mengembalikan URL file bila berhasil ditulis.
    func stop() async -> URL? {
        stopping = true
        if let active = scStream {
            try? await active.stopCapture()
            scStream = nil
        }
        micSessions.forEach { $0.stopRunning() }
        micSessions = []

        return await withCheckedContinuation { (cont: CheckedContinuation<URL?, Never>) in
            queue.async {
                guard let writer = self.writer else { cont.resume(returning: nil); return }
                self.writer = nil
                let inputs = [self.videoInput, self.systemInput].compactMap { $0 } + self.micWriterInputs
                self.videoInput = nil
                self.systemInput = nil
                self.micWriterInputs = []
                self.micInputs = [:]

                guard self.sessionStarted, writer.status == .writing else {
                    writer.cancelWriting()
                    cont.resume(returning: nil)
                    return
                }
                inputs.forEach { $0.markAsFinished() }
                writer.finishWriting {
                    cont.resume(returning: writer.status == .completed ? writer.outputURL : nil)
                }
            }
        }
    }

    // MARK: - Writing (selalu di `queue`)

    private func append(_ original: CMSampleBuffer, to input: AVAssetWriterInput?, isVideo: Bool) {
        guard let writer, let input, writer.status == .writing,
              CMSampleBufferDataIsReady(original) else { return }
        guard let offset = pauseOffset(for: CMSampleBufferGetPresentationTimeStamp(original)) else { return }
        var buffer = original
        if offset > .zero {
            guard let shifted = Self.shift(original, by: offset) else { return }
            buffer = shifted
        }
        if !sessionStarted {
            // Pada mode video, mulai sesi tepat di frame video pertama.
            if waitForVideo && !isVideo { return }
            writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(buffer))
            sessionStarted = true
        }
        if input.isReadyForMoreMediaData {
            input.append(buffer)
        }
    }

    private static func shift(_ buffer: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        guard count > 0 else { return nil }
        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count)
        for i in timing.indices {
            if timing[i].presentationTimeStamp.isValid {
                timing[i].presentationTimeStamp = timing[i].presentationTimeStamp - offset
            }
            if timing[i].decodeTimeStamp.isValid {
                timing[i].decodeTimeStamp = timing[i].decodeTimeStamp - offset
            }
        }
        var out: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: buffer,
                                                           sampleTimingEntryCount: count, sampleTimingArray: &timing,
                                                           sampleBufferOut: &out)
        return status == noErr ? out : nil
    }

    // MARK: - Bicara saat mute (selalu di `queue`)

    /// Suara mic di atas ±-29 dB selama lebih dari 1 detik (jeda bicara < 0,5 detik dimaklumi).
    private func detectMutedSpeech(muted: Bool, level: Float) {
        let now = CFAbsoluteTimeGetCurrent()
        guard muted else {
            mutedLoudSince = nil
            if mutedSpeechActive { mutedSpeechActive = false; onMutedSpeech?(false) }
            return
        }
        if level > 0.42 {
            if mutedLoudSince == nil || now - mutedLastLoud > 0.5 { mutedLoudSince = now }
            mutedLastLoud = now
            if !mutedSpeechActive, let since = mutedLoudSince, now - since >= 1.0 {
                mutedSpeechActive = true
                onMutedSpeech?(true)
            }
        } else if mutedSpeechActive, now - mutedLastLoud > 3 {
            // Sudah diam 3 detik: peringatan dihilangkan.
            mutedSpeechActive = false
            mutedLoudSince = nil
            onMutedSpeech?(false)
        }
    }

    // MARK: - Preview PiP (selalu di `queue`)

    private func reportPreview(_ buffer: CMSampleBuffer) {
        guard let onPreview, let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - previewAt >= 0.33 else { return }   // ±3 gambar per detik cukup untuk PiP
        previewAt = now
        var image = CIImage(cvPixelBuffer: pixels)
        let scale = min(1, 320 / max(image.extent.width, 1))   // kecil supaya ringan
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        if let cg = ciContext.createCGImage(image, from: image.extent) { onPreview(cg) }
    }

    // MARK: - Level meter (selalu di `queue`)

    private func reportLevel(_ buffer: CMSampleBuffer) {
        guard let onLevel else { return }
        levelPeak = max(levelPeak, Self.level(of: buffer))
        let now = CFAbsoluteTimeGetCurrent()
        if now - levelSentAt >= 1.0 / 30 {
            onLevel(levelPeak)
            levelPeak = 0
            levelSentAt = now
        }
    }

    /// RMS sample -> 0...1 (skala dB, -50 dB = 0).
    private static func level(of buffer: CMSampleBuffer) -> Float {
        guard let format = CMSampleBufferGetFormatDescription(buffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              let block = CMSampleBufferGetDataBuffer(buffer) else { return 0 }
        var length = 0
        var pointer: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: &length,
                                          totalLengthOut: nil, dataPointerOut: &pointer) == kCMBlockBufferNoErr,
              let pointer, length > 0 else { return 0 }

        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        var sum: Float = 0
        var count = 0
        if isFloat && asbd.mBitsPerChannel == 32 {
            count = length / 4
            pointer.withMemoryRebound(to: Float.self, capacity: count) { p in
                for i in 0..<count { sum += p[i] * p[i] }
            }
        } else if asbd.mBitsPerChannel == 16 {
            count = length / 2
            pointer.withMemoryRebound(to: Int16.self, capacity: count) { p in
                for i in 0..<count { let v = Float(p[i]) / 32768; sum += v * v }
            }
        }
        guard count > 0 else { return 0 }
        let rms = (sum / Float(count)).squareRoot()
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        return min(max((db + 50) / 50, 0), 1)
    }

    private static func isCompleteFrame(_ buffer: CMSampleBuffer) -> Bool {
        guard let array = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = array.first?[SCStreamFrameInfo.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return false }
        return status == .complete
    }

    // MARK: - Settings

    private static func addAudioInput(to writer: AVAssetWriter, channels: Int, bitrate: Int) -> AVAssetWriterInput {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: bitrate,
        ]
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        return input
    }

    private static func videoSize(for size: CGSize, scale: CGFloat) -> (Int, Int) {
        var w = max(size.width * scale, 2)
        var h = max(size.height * scale, 2)
        let fit = min(1, min(3840 / w, 2160 / h))
        w *= fit
        h *= fit
        // H.264 butuh dimensi genap.
        return (max(Int(w) / 2 * 2, 2), max(Int(h) / 2 * 2, 2))
    }

    private static func videoSettings(width: Int, height: Int) -> [String: Any] {
        let bitrate = min(max(width * height * 3, 2_000_000), 10_000_000)
        return [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: 30,
                AVVideoMaxKeyFrameIntervalKey: 60,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ] as [String: Any],
        ]
    }
}

// MARK: - ScreenCaptureKit

extension CaptureEngine: SCStreamOutput, SCStreamDelegate {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferIsValid(sampleBuffer) else { return }
        switch type {
        case .screen:
            guard videoInput != nil, Self.isCompleteFrame(sampleBuffer) else { return }
            append(sampleBuffer, to: videoInput, isVideo: true)
            reportPreview(sampleBuffer)
        case .audio:
            reportLevel(sampleBuffer)
            append(sampleBuffer, to: systemInput, isVideo: false)
        default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        guard !stopping else { return }
        onInterrupted?()
    }
}

// MARK: - Mikrofon

extension CaptureEngine: AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let muted = isMuted
        // Baca level SEBELUM dinolkan: untuk deteksi "bicara tapi masih mute".
        detectMutedSpeech(muted: muted, level: muted ? Self.level(of: sampleBuffer) : 0)
        // Mute = tetap menulis track mic, tapi isinya senyap, supaya sinkron tetap terjaga.
        if muted, let block = CMSampleBufferGetDataBuffer(sampleBuffer) {
            _ = CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0,
                                           dataLength: CMBlockBufferGetDataLength(block))
        }
        reportLevel(sampleBuffer)
        append(sampleBuffer, to: micInputs[ObjectIdentifier(output)], isVideo: false)
    }
}
