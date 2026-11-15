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
}
