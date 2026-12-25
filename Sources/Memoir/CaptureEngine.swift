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
    /// Hanya mikrofon (voice memo); satu atau lebih mic, masing-masing jadi track sendiri.
    case microphones([String])
}

enum CaptureError: LocalizedError {
    case noMicrophone, writerFailed(String)
    var errorDescription: String? {
        switch self {
        case .noMicrophone: return L10n.noMicrophoneError
        case .writerFailed(let m): return L10n.writerFailedError(m)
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
    private let pauses = PauseTracker()
    /// Hanya untuk mendeteksi "bicara tapi masih mute".
    private let audioMeter = CaptureAudioMeter()
    private let systemMeter = CaptureAudioMeter()
    private let micMeter = CaptureAudioMeter()
    /// UID mic pilihan untuk sumber `.video` / `.audio` (nil = default sistem). Diisi sebelum `start`.
    var preferredMicUID: String?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var systemInput: AVAssetWriterInput?
    private var sessionStarted = false
    private var waitForVideo = false
    private var stopping = false

    /// Dipanggil bila stream berhenti sendiri (jendela ditutup, izin dicabut, dll).
    var onInterrupted: (() -> Void)?
    /// Level suara 0...1 untuk pita dua jalur: suara Mac/aplikasi, dan mic (senyap saat mute).
    /// Dikirim ±30x per detik dari antrean capture.
    var onSystemLevel: ((Float) -> Void)?
    var onMicLevel: ((Float) -> Void)?
    /// Gambar kecil dari video yang sedang direkam (±7 fps saat tutup, 30 fps saat terbuka), untuk PiP.
    var onPreview: ((CGImage) -> Void)?
    /// true = Anda terdeteksi bicara (>1 detik) padahal mic sedang mute; false = sudah berhenti / unmute.
    var onMutedSpeech: ((Bool) -> Void)?
    private var previewAt: CFAbsoluteTime = 0
    private var previewInterval: CFAbsoluteTime = 0.14
    private var previewWidth = CaptureEngine.collapsedPreviewWidth
    /// PiP saat notch tertutup hanya selebar 36 pt.
    private static let collapsedPreviewWidth: CGFloat = 144
    /// Frame video terakhir, untuk menggambar ulang pratinjau yang lebih tajam saat panel dibuka
    /// (layar yang diam tidak mengirim frame baru).
    private var lastPixels: CVPixelBuffer?
    /// Dibuat saat pertama dipakai: konteks GPU-nya tidak perlu ada selama Memoir menganggur.
    private lazy var ciContext = CIContext(options: [.cacheIntermediates: false])
    private var annotationSnapshot = AnnotationSnapshot.empty
    private var pixelBufferPool: CVPixelBufferPool?
    private var poolSize: (Int, Int) = (0, 0)
    private var cachedWindowFrame: (id: CGWindowID, frame: CGRect, at: CFAbsoluteTime)?

    func setMuted(_ value: Bool) {
        lock.lock(); muted = value; lock.unlock()
    }

    /// Pratinjau dibuat seukuran yang benar-benar tampil: kecil & jarang saat notch tertutup, tajam & mulus saat terbuka.
    func setPreviewDetail(expanded: Bool, large: Bool) {
        let width: CGFloat = expanded ? (large ? 560 : 400) : Self.collapsedPreviewWidth
        lock.lock()
        let grew = width > previewWidth
        previewWidth = width
        previewInterval = expanded ? 0 : 0.14
        lock.unlock()
        guard grew else { return }
        queue.async {
            guard let pixels = self.lastPixels else { return }
            self.sendPreview(pixels)
        }
    }

    func setAnnotations(_ snapshot: AnnotationSnapshot) {
        lock.lock(); annotationSnapshot = snapshot; lock.unlock()
    }

    private var isMuted: Bool {
        lock.lock(); defer { lock.unlock() }
        return muted
    }

    func setPaused(_ value: Bool) {
        pauses.setPaused(value)
    }

    // MARK: - Start

    func start(source: CaptureSource, outputURL: URL) async throws {
        try? FileManager.default.removeItem(at: outputURL)
        sessionStarted = false
        stopping = false
        pauses.reset()
        audioMeter.reset()
        systemMeter.reset()
        micMeter.reset()
        previewAt = 0
        pixelBufferPool = nil
        poolSize = (0, 0)
        cachedWindowFrame = nil
        queue.sync { lastPixels = nil }

        var micDevices: [AVCaptureDevice] = []
        var filter: SCContentFilter?
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        // Fragmented: tiap ±5 detik ditulis utuh, jadi bila app crash / Mac mati, rekamannya tetap bisa dipulihkan.
        writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        switch source {
        case .video(let contentFilter, let pointSize, let scale, let includeMic):
            let (w, h) = Self.videoSize(for: pointSize, scale: scale)
            config.width = w
            config.height = h
            config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.showsCursor = true
            config.scalesToFit = true
            config.queueDepth = 6

            let video = AVAssetWriterInput(mediaType: .video, outputSettings: Self.videoSettings(width: w, height: h))
            video.expectsMediaDataInRealTime = true
            writer.add(video)
            videoInput = video
            filter = contentFilter
            systemInput = Self.addAudioInput(to: writer, channels: 2, bitrate: 160_000)
            micDevices = selectedMicIfNeeded(includeMic)
            waitForVideo = true

        case .audio(let contentFilter, let includeMic):
            // .mov sementara: suara sumber + mic di track terpisah, dicampur PostProcessor jadi .m4a.
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            videoInput = nil
            filter = contentFilter
            systemInput = Self.addAudioInput(to: writer, channels: 2, bitrate: 160_000)
            micDevices = selectedMicIfNeeded(includeMic)
            waitForVideo = false

        case .microphones(let ids):
            micDevices = ids.compactMap { AVCaptureDevice(uniqueID: $0) }
            guard !micDevices.isEmpty else { throw CaptureError.noMicrophone }
            // .mov sementara: tiap mic satu track, digabung/dipisah oleh PostProcessor.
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

    /// Mengganti isi yang direkam tanpa memutus file (mis. pindah ke jendela lain milik aplikasi yang sama).
    func updateFilter(_ filter: SCContentFilter) async {
        guard let stream = scStream, !stopping else { return }
        try? await stream.updateContentFilter(filter)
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
                self.lastPixels = nil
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
        guard let offset = pauses.offset(for: CMSampleBufferGetPresentationTimeStamp(original)) else { return }
        var buffer = original
        if offset > .zero {
            guard let shifted = PauseTracker.shift(original, by: offset) else { return }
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

    // MARK: - Preview PiP (selalu di `queue`)

    private func reportPreview(_ buffer: CMSampleBuffer) {
        guard onPreview != nil, let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        lastPixels = pixels
        lock.lock()
        let interval = previewInterval
        lock.unlock()
        let now = CFAbsoluteTimeGetCurrent()
        guard now - previewAt >= interval else { return }
        previewAt = now
        sendPreview(pixels)
    }

    private func sendPreview(_ pixels: CVPixelBuffer) {
        guard let onPreview else { return }
        lock.lock()
        let width = previewWidth
        lock.unlock()
        var image = CIImage(cvPixelBuffer: pixels)
        let scale = min(1, width / max(image.extent.width, 1))
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        if let cg = ciContext.createCGImage(image, from: image.extent) { onPreview(cg) }
    }

    // MARK: - Komposit coretan ke video (selalu di `queue`)

    private func compositeAnnotations(on sampleBuffer: CMSampleBuffer) -> CMSampleBuffer {
        lock.lock()
        let snapshot = annotationSnapshot
        lock.unlock()
        // Bubble kamera (CameraBubble.swift) ikut ditempel selama tampil di layar.
        let camera = snapshot.target == .none ? nil : BubbleCamera.shared.overlay()
        guard snapshot.hasContent || camera != nil,
              let srcBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let sourceBounds = resolveSourceBounds(for: snapshot.target),
              sourceBounds.width > 1, sourceBounds.height > 1 else {
            return sampleBuffer
        }

        let width = CVPixelBufferGetWidth(srcBuffer)
        let height = CVPixelBufferGetHeight(srcBuffer)
        guard width > 0, height > 0,
              let pool = ensurePixelBufferPool(width: width, height: height) else {
            return sampleBuffer
        }

        var dstOpt: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &dstOpt) == kCVReturnSuccess,
              let dstBuffer = dstOpt else {
            return sampleBuffer
        }

        CVPixelBufferLockBaseAddress(srcBuffer, .readOnly)
        CVPixelBufferLockBaseAddress(dstBuffer, [])
        defer {
            CVPixelBufferUnlockBaseAddress(dstBuffer, [])
            CVPixelBufferUnlockBaseAddress(srcBuffer, .readOnly)
        }

        guard let srcBase = CVPixelBufferGetBaseAddress(srcBuffer),
              let dstBase = CVPixelBufferGetBaseAddress(dstBuffer) else {
            return sampleBuffer
        }

        let srcBPR = CVPixelBufferGetBytesPerRow(srcBuffer)
        let dstBPR = CVPixelBufferGetBytesPerRow(dstBuffer)
        if srcBPR == dstBPR {
            memcpy(dstBase, srcBase, srcBPR * height)
        } else {
            let rowBytes = min(srcBPR, dstBPR)
            for y in 0..<height {
                memcpy(dstBase.advanced(by: y * dstBPR), srcBase.advanced(by: y * srcBPR), rowBytes)
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: dstBase, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: dstBPR,
                                  space: colorSpace, bitmapInfo: bitmapInfo) else {
            return sampleBuffer
        }

        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        let scale = CGSize(width: CGFloat(width) / sourceBounds.width,
                           height: CGFloat(height) / sourceBounds.height)
        for stroke in snapshot.allStrokes {
            AnnotationRenderer.draw(stroke, origin: sourceBounds.origin, scale: scale, in: ctx)
        }
        if let camera {
            CameraOverlayRenderer.draw(camera, sourceBounds: sourceBounds,
                                       videoSize: CGSize(width: width, height: height), in: ctx)
        }

        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                                                           imageBuffer: dstBuffer,
                                                           formatDescriptionOut: &formatDesc) == noErr,
              let formatDesc else {
            return sampleBuffer
        }
        var timing = CMSampleTimingInfo(
            duration: CMSampleBufferGetDuration(sampleBuffer),
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
            decodeTimeStamp: CMSampleBufferGetDecodeTimeStamp(sampleBuffer)
        )
        var outBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                                                              imageBuffer: dstBuffer,
                                                              formatDescription: formatDesc,
                                                              sampleTiming: &timing,
                                                              sampleBufferOut: &outBuffer)
        return (status == noErr ? outBuffer : nil) ?? sampleBuffer
    }

    private func ensurePixelBufferPool(width: Int, height: Int) -> CVPixelBufferPool? {
        if let pool = pixelBufferPool, poolSize == (width, height) { return pool }
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ]
        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool) == kCVReturnSuccess else {
            return nil
        }
        pixelBufferPool = pool
        poolSize = (width, height)
        return pool
    }

    private func resolveSourceBounds(for target: AnnotationTarget) -> CGRect? {
        switch target {
        case .none:
            return nil
        case .display(let rect):
            return rect
        case .window(let wid):
            let now = CFAbsoluteTimeGetCurrent()
            if let cached = cachedWindowFrame, cached.id == wid, now - cached.at < 0.05 {
                return cached.frame
            }
            guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], wid) as? [[String: Any]],
                  let bounds = list.first?[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else {
                return cachedWindowFrame?.id == wid ? cachedWindowFrame?.frame : nil
            }
            cachedWindowFrame = (wid, frame, now)
            return frame
        }
    }

    private static func isCompleteFrame(_ buffer: CMSampleBuffer) -> Bool {
        guard let array = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = array.first?[SCStreamFrameInfo.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return false }
        return status == .complete
    }

    // MARK: - Settings

    /// Mic untuk rekaman Online: `preferredMicUID` bila masih terhubung, kalau tidak default sistem.
    private func selectedMicIfNeeded(_ includeMic: Bool) -> [AVCaptureDevice] {
        guard includeMic else { return [] }
        if let uid = preferredMicUID, let device = AVCaptureDevice(uniqueID: uid) { return [device] }
        guard let mic = AVCaptureDevice.default(for: .audio) else { return [] }
        return [mic]
    }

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
            let composited = compositeAnnotations(on: sampleBuffer)
            append(composited, to: videoInput, isVideo: true)
            reportPreview(composited)
        case .audio:
            systemMeter.report(sampleBuffer, onLevel: onSystemLevel)
            append(sampleBuffer, to: systemInput, isVideo: false)
        default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        guard !stopping else { return }
        Log.capture.error("SCStream berhenti tak terduga: \(error.localizedDescription, privacy: .public)")
        onInterrupted?()
    }
}

// MARK: - Mikrofon

extension CaptureEngine: AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let muted = isMuted
        // Baca level SEBELUM dinolkan: untuk deteksi "bicara tapi masih mute".
        audioMeter.detectMutedSpeech(muted: muted, buffer: sampleBuffer, onChanged: onMutedSpeech)
        // Mute = tetap menulis track mic, tapi isinya senyap, supaya sinkron tetap terjaga.
        if muted, let block = CMSampleBufferGetDataBuffer(sampleBuffer) {
            _ = CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0,
                                           dataLength: CMBlockBufferGetDataLength(block))
        }
        micMeter.report(sampleBuffer, onLevel: onMicLevel)
        append(sampleBuffer, to: micInputs[ObjectIdentifier(output)], isVideo: false)
    }
}
