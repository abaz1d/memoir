import AudioToolbox
import AVFoundation
import CoreMedia
import Foundation

/// Menjaga daftar jeda dan menggeser timestamp sample supaya jeda tidak meninggalkan lubang waktu.
final class PauseTracker {
    private let lock = NSLock()
    private var intervals: [(CMTime, CMTime)] = []
    private var activeStart: CMTime?

    func setPaused(_ paused: Bool) {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        lock.lock(); defer { lock.unlock() }
        if paused, activeStart == nil {
            activeStart = now
        } else if !paused, let start = activeStart {
            intervals.append((start, now))
            activeStart = nil
        }
    }

    /// nil = sample jatuh di masa jeda (dibuang); selain itu offset yang dikurangkan dari timestamp.
    func offset(for pts: CMTime) -> CMTime? {
        lock.lock(); defer { lock.unlock() }
        if let start = activeStart, pts >= start { return nil }
        var total = CMTime.zero
        for (start, end) in intervals {
            if pts >= end { total = total + (end - start) }
            else if pts >= start { return nil }
        }
        return total
    }

    /// Fungsi sinkron: NSLock tidak boleh dipanggil langsung dari konteks async.
    func reset() {
        lock.lock(); defer { lock.unlock() }
        intervals = []
        activeStart = nil
    }

    static func shift(_ buffer: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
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
}

/// Menghitung level RMS suara (0...1, skala dB dengan dasar -50 dB) dan mendeteksi bicara saat mute.
/// Selalu dipanggil dari antrean capture.
final class CaptureAudioMeter {
    private var peak: Float = 0
    private var sentAt: CFAbsoluteTime = 0
    private var mutedLoudSince: CFAbsoluteTime?
    private var mutedLastLoud: CFAbsoluteTime = 0
    private var mutedSpeechActive = false

    func reset() {
        peak = 0
        sentAt = 0
        mutedLoudSince = nil
        mutedLastLoud = 0
        mutedSpeechActive = false
    }

    func report(_ buffer: CMSampleBuffer, onLevel: ((Float) -> Void)?) {
        guard let onLevel else { return }
        peak = max(peak, Self.level(of: buffer))
        let now = CFAbsoluteTimeGetCurrent()
        if now - sentAt >= 1.0 / 30 {
            onLevel(peak)
            peak = 0
            sentAt = now
        }
    }

    /// Suara mic di atas ±-29 dB selama lebih dari 1 detik (jeda bicara < 0,5 detik dimaklumi).
    func detectMutedSpeech(muted: Bool, buffer: CMSampleBuffer, onChanged: ((Bool) -> Void)?) {
        let now = CFAbsoluteTimeGetCurrent()
        guard muted else {
            mutedLoudSince = nil
            if mutedSpeechActive { mutedSpeechActive = false; onChanged?(false) }
            return
        }
        let level = Self.level(of: buffer)
        if level > 0.42 {
            if mutedLoudSince == nil || now - mutedLastLoud > 0.5 { mutedLoudSince = now }
            mutedLastLoud = now
            if !mutedSpeechActive, let since = mutedLoudSince, now - since >= 1.0 {
                mutedSpeechActive = true
                onChanged?(true)
            }
        } else if mutedSpeechActive, now - mutedLastLoud > 3 {
            // Sudah diam 3 detik: peringatan dihilangkan.
            mutedSpeechActive = false
            mutedLoudSince = nil
            onChanged?(false)
        }
    }

    /// RMS sample -> 0...1 (skala dB, -50 dB = 0; harus sama dengan offscreen.js).
    static func level(of buffer: CMSampleBuffer) -> Float {
        guard let format = CMSampleBufferGetFormatDescription(buffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              let block = CMSampleBufferGetDataBuffer(buffer) else { return 0 }
        var length = 0
        var pointer: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: &length,
                                          totalLengthOut: nil, dataPointerOut: &pointer) == kCMBlockBufferNoErr,
              let pointer, length > 0 else { return 0 }

        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let channels = max(Int(asbd.mChannelsPerFrame), 1)
        let nonInterleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        // Lebar satu sample dalam byte (24-bit bisa 3 byte rapat atau 4 byte).
        let sampleBytes = asbd.mBytesPerFrame > 0 ? Int(asbd.mBytesPerFrame) / (nonInterleaved ? 1 : channels) : 0
        if isFloat && asbd.mBitsPerChannel == 32 {
            let count = length / 4
            return pointer.withMemoryRebound(to: Float.self, capacity: count) { p in
                level(ofFloats: p, count: count)
            }
        }
        var sum: Float = 0
        var count = 0
        if asbd.mBitsPerChannel == 16 {
            count = length / 2
            pointer.withMemoryRebound(to: Int16.self, capacity: count) { p in
                for i in 0..<count { let v = Float(p[i]) / 32768; sum += v * v }
            }
        } else if !isFloat && asbd.mBitsPerChannel == 24 && sampleBytes == 3 {
            count = length / 3
            pointer.withMemoryRebound(to: UInt8.self, capacity: length) { p in
                for i in 0..<count {
                    let b = i * 3
                    var v = Int32(p[b]) | (Int32(p[b + 1]) << 8) | (Int32(p[b + 2]) << 16)
                    if v & 0x80_0000 != 0 { v |= ~Int32(0xFF_FFFF) }
                    let f = Float(v) / 8_388_608
                    sum += f * f
                }
            }
        } else if !isFloat && (asbd.mBitsPerChannel == 32 || (asbd.mBitsPerChannel == 24 && sampleBytes == 4)) {
            // 24-bit dalam wadah 4 byte: rata atas = skala 32-bit, rata bawah = skala 24-bit.
            let alignedHigh = asbd.mFormatFlags & kAudioFormatFlagIsAlignedHigh != 0
            let scale: Float = asbd.mBitsPerChannel == 32 || alignedHigh ? 2_147_483_648 : 8_388_608
            count = length / 4
            pointer.withMemoryRebound(to: Int32.self, capacity: count) { p in
                for i in 0..<count { let v = Float(p[i]) / scale; sum += v * v }
            }
        }
        guard count > 0 else { return 0 }
        return normalizedDB(rms: (sum / Float(count)).squareRoot())
    }

    static func level(ofFloats pointer: UnsafePointer<Float>, count: Int) -> Float {
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<count {
            let v = pointer[i]
            sum += v * v
        }
        return normalizedDB(rms: (sum / Float(count)).squareRoot())
    }

    static func normalizedDB(rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        return min(max((db + 50) / 50, 0), 1)
    }
}

/// Memantau intensitas input mikrofon secara ringan (tanpa menulis ke disk) untuk pratinjau Offline.
/// Memakai Core Audio `AudioQueue` agar tetap stabil di mic bawaan maupun headset Bluetooth,
/// dengan cadangan `AVCaptureSession` bila driver menolak `AudioQueue`.
final class MicInputMonitor: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let sessionQueue = DispatchQueue(label: "memoir.mic.preview.session")
    private let sampleQueue = DispatchQueue(label: "memoir.mic.preview.samples")
    private var audioQueue: AudioQueueRef?
    private var session: AVCaptureSession?
    private var watchdog: DispatchSourceTimer?
    private var activeDeviceID: String?
    private var usingAudioQueue = false
    private var levelHandler: (@Sendable (Float) -> Void)?
    private var pendingPeak: Float = 0
    private var lastSentAt: CFAbsoluteTime = 0
    private var lastCallbackAt: CFAbsoluteTime = 0
    private var lastRestartAt: CFAbsoluteTime = 0
    private var lastNonZeroAt: CFAbsoluteTime = 0
    private var startedAt: CFAbsoluteTime = 0
    private var triedSessionFallback = false

    func start(deviceID: String?, onLevel: @escaping @Sendable (Float) -> Void) {
        sessionQueue.async { [weak self] in
            self?.begin(deviceID: deviceID, onLevel: onLevel)
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            self?.tearDown()
        }
    }

    func stopAndWait() async {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                self?.tearDown()
                continuation.resume()
            }
        }
    }

    private func begin(deviceID: String?, onLevel: @escaping @Sendable (Float) -> Void) {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            tearDown()
            return
        }
        let targetUID = deviceID
            ?? AudioDevices.defaultInputUID()
            ?? AVCaptureDevice.default(for: .audio)?.uniqueID
        guard let targetUID else {
            tearDown()
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        let stalled = sampleQueue.sync { now - lastCallbackAt > 1.5 }
        let isRunning = (audioQueue != nil) || (session?.isRunning == true)
        if activeDeviceID == targetUID, isRunning, !stalled {
            sampleQueue.sync { self.levelHandler = onLevel }
            return
        }

        tearDown()
        sampleQueue.sync {
            self.levelHandler = onLevel
            self.pendingPeak = 0
            self.lastSentAt = 0
            let started = CFAbsoluteTimeGetCurrent()
            self.lastCallbackAt = started
            self.lastNonZeroAt = started
            self.startedAt = started
            self.triedSessionFallback = false
        }

        if startAudioQueue(uid: targetUID) {
            usingAudioQueue = true
            activeDeviceID = targetUID
            startWatchdog(for: targetUID)
            NSLog("[Memoir] MicMonitor: AudioQueue aktif untuk %@", targetUID)
        } else if startCaptureSession(uid: targetUID) {
            usingAudioQueue = false
            activeDeviceID = targetUID
            startWatchdog(for: targetUID)
            NSLog("[Memoir] MicMonitor: AVCaptureSession aktif untuk %@", targetUID)
        } else {
            NSLog("[Memoir] MicMonitor: gagal memulai AudioQueue & AVCaptureSession untuk %@", targetUID)
            tearDown()
        }
    }

    private func startAudioQueue(uid: String) -> Bool {
        let rate = AudioDevices.nominalSampleRate(uid: uid) ?? 48_000
        var format = AudioStreamBasicDescription(
            mSampleRate: rate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var queueRef: AudioQueueRef?
        let createStatus = AudioQueueNewInputWithDispatchQueue(&queueRef, &format, 0, sampleQueue) { [weak self] queue, buffer, _, _, _ in
            guard let self else { return }
            let byteSize = Int(buffer.pointee.mAudioDataByteSize)
            if byteSize >= 4 {
                let count = byteSize / 4
                let ptr = buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self)
                let level = CaptureAudioMeter.level(ofFloats: ptr, count: count)
                if level > 0 || ptr[0] != 0 {
                    self.lastNonZeroAt = CFAbsoluteTimeGetCurrent()
                }
                self.emitRawLevel(level)
            }
            _ = AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
        }
        guard createStatus == noErr, let aq = queueRef else {
            NSLog("[Memoir] MicMonitor: AudioQueueNewInput gagal status=%d", createStatus)
            return false
        }

        var cfUID: CFString = uid as CFString
        let uidSize = UInt32(MemoryLayout<CFString>.size)
        let deviceStatus = withUnsafePointer(to: &cfUID) { ptr in
            AudioQueueSetProperty(aq, kAudioQueueProperty_CurrentDevice, ptr, uidSize)
        }
        guard deviceStatus == noErr else {
            NSLog("[Memoir] MicMonitor: SetCurrentDevice gagal status=%d uid=%@", deviceStatus, uid)
            AudioQueueDispose(aq, true)
            return false
        }

        let bufferBytes = UInt32(max(Int(rate * 0.03) * 4, 2048))
        for _ in 0..<3 {
            var buf: AudioQueueBufferRef?
            guard AudioQueueAllocateBuffer(aq, bufferBytes, &buf) == noErr, let buf,
                  AudioQueueEnqueueBuffer(aq, buf, 0, nil) == noErr else {
                AudioQueueDispose(aq, true)
                return false
            }
        }
        let startStatus = AudioQueueStart(aq, nil)
        guard startStatus == noErr else {
            NSLog("[Memoir] MicMonitor: AudioQueueStart gagal status=%d", startStatus)
            AudioQueueDispose(aq, true)
            return false
        }
        audioQueue = aq
        return true
    }

    private func startCaptureSession(uid: String) -> Bool {
        let device = AVCaptureDevice(uniqueID: uid) ?? AVCaptureDevice.default(for: .audio)
        guard let device else { return false }
        let session = AVCaptureSession()
        session.beginConfiguration()
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                return false
            }
            session.addInput(input)

            let output = AVCaptureAudioDataOutput()
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVNumberOfChannelsKey: 1,
            ]
            output.setSampleBufferDelegate(self, queue: sampleQueue)
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                return false
            }
            session.addOutput(output)
            session.commitConfiguration()
            session.startRunning()
            self.session = session
            return session.isRunning
        } catch {
            session.commitConfiguration()
            return false
        }
    }

    private func startWatchdog(for uid: String) {
        let timer = DispatchSource.makeTimerSource(queue: sampleQueue)
        timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let now = CFAbsoluteTimeGetCurrent()
            // Bila callback sempat terhenti (>150 ms), turunkan jarum meter agar tidak membeku di angka lama.
            if now - self.lastCallbackAt > 0.15 {
                self.levelHandler?(0)
            }
            // Jika AudioQueue hanya mengirim nol murni >1,5 detik sejak mulai, pindah ke AVCaptureSession.
            if self.usingAudioQueue, !self.triedSessionFallback,
               now - self.startedAt > 1.5, self.lastNonZeroAt <= self.startedAt {
                self.triedSessionFallback = true
                NSLog("[Memoir] MicMonitor: AudioQueue nol murni >1.5s, beralih ke AVCaptureSession (%@)", uid)
                self.sessionQueue.async { [weak self] in
                    guard let self, self.activeDeviceID == uid, let handler = self.sampleQueue.sync(execute: { self.levelHandler }) else { return }
                    self.tearDown()
                    self.sampleQueue.sync {
                        self.levelHandler = handler
                        self.lastCallbackAt = CFAbsoluteTimeGetCurrent()
                    }
                    if self.startCaptureSession(uid: uid) {
                        self.usingAudioQueue = false
                        self.activeDeviceID = uid
                        self.startWatchdog(for: uid)
                        NSLog("[Memoir] MicMonitor: fallback AVCaptureSession aktif untuk %@", uid)
                    }
                }
                return
            }
            // Bila stream benar-benar macet >2 detik (mis. transisi profil Bluetooth HFP), coba sambung ulang.
            if now - self.lastCallbackAt > 2.0, now - self.lastRestartAt > 3.0 {
                self.lastRestartAt = now
                let handler = self.levelHandler
                self.sessionQueue.async { [weak self] in
                    guard let self, let handler, self.activeDeviceID == uid else { return }
                    self.begin(deviceID: uid, onLevel: handler)
                }
            }
        }
        timer.resume()
        watchdog = timer
    }

    private func emitRawLevel(_ raw: Float) {
        let now = CFAbsoluteTimeGetCurrent()
        lastCallbackAt = now
        pendingPeak = max(pendingPeak, raw)
        if now - lastSentAt >= 1.0 / 30 {
            let value = pendingPeak
            pendingPeak = 0
            lastSentAt = now
            levelHandler?(value)
        }
    }

    private func tearDown() {
        watchdog?.cancel()
        watchdog = nil
        if let aq = audioQueue {
            audioQueue = nil
            AudioQueueStop(aq, true)
            AudioQueueDispose(aq, true)
        }
        if let session {
            self.session = nil
            session.stopRunning()
        }
        activeDeviceID = nil
        usingAudioQueue = false
        sampleQueue.sync {
            levelHandler = nil
            pendingPeak = 0
            lastSentAt = 0
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let raw = CaptureAudioMeter.level(of: sampleBuffer)
        emitRawLevel(raw)
    }
}
