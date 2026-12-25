import AVFoundation
import Foundation

/// Mendeteksi bocoran suara speaker (audio tab/sistem yang ikut masuk ke mikrofon)
/// lalu meredam track mic secara adaptif saat suara sumber dominan, sambil tetap
/// meloloskan suara pengguna ketika berbicara langsung ke mikrofon.
enum AudioBleedSuppressor {
    struct BleedMatch: Equatable {
        let lagFrames: Int
        let bleedRatio: Float
        let correlation: Float
    }

    static let sampleRate: Double = 48_000
    static let hopSamples = 480 // 10 ms per frame
    private static let minCorrelation: Float = 0.25
    private static let maxLagFrames = 80 // ±800 ms
    private static let activeThreshold: Float = 0.015
    private static let duckFloor: Float = 0.06 // ~-24 dB saat hanya bocoran speaker

    /// Menggabungkan `system` dan `mic` (+ `lateMic`) dengan peredam bocoran speaker bila terdeteksi.
    /// Mengembalikan `false` jika tidak ada bocoran terdeteksi (mis. memakai headset), sehingga
    /// pemanggil bisa memakai jalur mix standar tanpa mengubah audio asli.
    static func mixIfBleedDetected(
        system: [AVAssetTrack],
        mic: [AVAssetTrack],
        lateMic: [AVAssetTrack],
        lateShift: CMTime,
        micGain: Float,
        to url: URL
    ) async throws -> Bool {
        let allMic = mic + lateMic
        guard !system.isEmpty, !allMic.isEmpty else { return false }

        let sysComp = AVMutableComposition()
        try await insert(system.map { ($0, CMTime.zero) }, into: sysComp)

        let micComp = AVMutableComposition()
        let micItems = mic.map { ($0, CMTime.zero) } + lateMic.map { ($0, lateShift) }
        try await insert(micItems, into: micComp)

        let sysTracks = sysComp.tracks(withMediaType: .audio)
        let micTracks = micComp.tracks(withMediaType: .audio)
        guard !sysTracks.isEmpty, !micTracks.isEmpty else { return false }

        let sysRMS = try readRMSFrames(from: sysComp, tracks: sysTracks)
        let micRMS = try readRMSFrames(from: micComp, tracks: micTracks)

        guard let match = detectBleed(tabRMS: sysRMS, micRMS: micRMS) else {
            Log.post.notice("bleed-check: tidak ada bocoran speaker signifikan, memakai mix standar")
            return false
        }

        Log.post.notice(
            "bleed-check: terdeteksi bocoran (corr=\(match.correlation, privacy: .public), lag=\(match.lagFrames * 10, privacy: .public)ms, ratio=\(match.bleedRatio, privacy: .public)), menerapkan auto-ducking"
        )

        let gains = duckingCurve(
            tabRMS: sysRMS,
            micRMS: micRMS,
            lagFrames: match.lagFrames,
            bleedRatio: match.bleedRatio
        )
        try await renderMixedM4A(
            sysComp: sysComp,
            sysTracks: sysTracks,
            micComp: micComp,
            micTracks: micTracks,
            micGain: micGain,
            duckGains: gains,
            to: url
        )
        return true
    }

    // MARK: - Analisis amplop & kurva ducking (murni, mudah diuji)

    static func detectBleed(tabRMS: [Float], micRMS: [Float]) -> BleedMatch? {
        let count = min(tabRMS.count, micRMS.count)
        guard count > 60 else { return nil }

        // Cari jendela aktif (hingga 3 menit = 18.000 frame) mulai sedikit sebelum ucapan sumber pertama.
        let firstActive = tabRMS.firstIndex(where: { $0 > activeThreshold }) ?? 0
        let startIdx = max(0, firstActive - 25)
        let windowLen = min(count - startIdx, 18_000)
        guard windowLen > 60 else { return nil }

        let tabSlice = Array(tabRMS[startIdx..<(startIdx + windowLen)])
        let micSlice = Array(micRMS[startIdx..<(startIdx + windowLen)])

        let activeCount = tabSlice.reduce(0) { $0 + ($1 > activeThreshold ? 1 : 0) }
        guard activeCount >= 50 else { return nil }

        // Fokus ke frame di sekitar aktivitas sumber (±0,8 dtk) agar monolog panjang pengguna saat sumber diam
        // tidak mengencerkan variansi mic; kompresi log mencegah ledakan suara pengguna menggeser lag.
        var nearTab = [Bool](repeating: false, count: windowLen)
        var lastOn = -1000
        for i in 0..<windowLen {
            if tabSlice[i] > activeThreshold { lastOn = i }
            if i - lastOn <= maxLagFrames { nearTab[i] = true }
        }
        var nextOn = windowLen + 1000
        for i in stride(from: windowLen - 1, through: 0, by: -1) {
            if tabSlice[i] > activeThreshold { nextOn = i }
            if nextOn - i <= maxLagFrames { nearTab[i] = true }
        }

        let lt = tabSlice.map { log1p($0 * 40) }
        let lm = micSlice.map { log1p($0 * 40) }

        var bestCorr: Float = -1
        var bestLag = 0
        let maxLag = min(maxLagFrames, windowLen / 3)
        for lag in (-maxLag)...maxLag {
            let lo = max(0, -lag)
            let hi = min(windowLen, windowLen - lag)
            var n = 0
            var sumT: Float = 0
            var sumM: Float = 0
            for i in lo..<hi where nearTab[i] {
                sumT += lt[i]
                sumM += lm[i + lag]
                n += 1
            }
            guard n > 40 else { continue }
            let meanT = sumT / Float(n)
            let meanM = sumM / Float(n)
            var dot: Float = 0
            var varT: Float = 0
            var varM: Float = 0
            for i in lo..<hi where nearTab[i] {
                let dt = lt[i] - meanT
                let dm = lm[i + lag] - meanM
                dot += dt * dm
                varT += dt * dt
                varM += dm * dm
            }
            let denom = sqrt(varT * varM)
            guard denom > 1e-6 else { continue }
            let corr = dot / denom
            if corr > bestCorr {
                bestCorr = corr
                bestLag = lag
            }
        }

        guard bestCorr >= minCorrelation else { return nil }

        // Estimasi rasio bocoran speaker (persentil ke-35 mic/tab pada frame sumber yang aktif
        // agar momen pengguna ikut bicara bersamaan tidak menaikkan estimasi bocoran).
        var ratios: [Float] = []
        let lo = max(0, -bestLag)
        let hi = min(count, micRMS.count - bestLag)
        for i in lo..<hi where tabRMS[i] > activeThreshold {
            let m = micRMS[i + bestLag]
            if m > 0 { ratios.append(m / tabRMS[i]) }
        }
        guard !ratios.isEmpty else { return nil }
        ratios.sort()
        let ref = ratios[ratios.count * 35 / 100]
        let clampedRatio = min(max(ref, 0.15), 1.5)
        return BleedMatch(lagFrames: bestLag, bleedRatio: clampedRatio, correlation: bestCorr)
    }

    static func duckingCurve(
        tabRMS: [Float],
        micRMS: [Float],
        lagFrames: Int,
        bleedRatio: Float
    ) -> [Float] {
        guard !micRMS.isEmpty else { return [] }
        var gains = [Float]()
        gains.reserveCapacity(micRMS.count)

        var current: Float = 1.0
        let attack: Float = 0.50  // cepat menutup (~20 ms) saat bocoran datang
        let release: Float = 0.08 // halus membuka (~200 ms) saat kembali normal

        for j in 0..<micRMS.count {
            let tabCenter = j - lagFrames
            var localTab: Float = 0
            if !tabRMS.isEmpty {
                let lo = max(0, tabCenter - 2)
                let hi = min(tabRMS.count - 1, tabCenter + 2)
                if lo <= hi {
                    for k in lo...hi where tabRMS[k] > localTab {
                        localTab = tabRMS[k]
                    }
                }
            }

            let expectedBleed = bleedRatio * localTab
            let isBleedOnly = localTab > 0.012 && micRMS[j] <= expectedBleed * 1.85
            let target: Float = isBleedOnly ? duckFloor : 1.0
            let coeff = target < current ? attack : release
            current += (target - current) * coeff
            gains.append(current)
        }
        return gains
    }

    // MARK: - Pemrosesan AVAsset (streaming PCM)

    private static func insert(_ items: [(track: AVAssetTrack, shift: CMTime)], into comp: AVMutableComposition) async throws {
        for (track, shift) in items {
            let range = try await track.load(.timeRange)
            guard range.duration > .zero,
                  let target = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            try target.insertTimeRange(range, of: track, at: range.start + shift)
        }
    }

    private static func pcmSettings(channels: Int) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
        ]
    }

    private static func readRMSFrames(from asset: AVAsset, tracks: [AVAssetTrack]) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: pcmSettings(channels: 1))
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw PostProcessor.Failure() }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? PostProcessor.Failure() }

        var frames: [Float] = []
        var accumSq: Float = 0
        var countInHop = 0

        while let sb = output.copyNextSampleBuffer() {
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr) == noErr,
                  let ptr else { continue }
            let sampleCount = length / MemoryLayout<Float>.size
            ptr.withMemoryRebound(to: Float.self, capacity: sampleCount) { samples in
                for i in 0..<sampleCount {
                    let v = samples[i]
                    accumSq += v * v
                    countInHop += 1
                    if countInHop == hopSamples {
                        frames.append(sqrt(accumSq / Float(hopSamples)))
                        accumSq = 0
                        countInHop = 0
                    }
                }
            }
        }
        if countInHop > 0 {
            frames.append(sqrt(accumSq / Float(countInHop)))
        }
        if reader.status == .failed { throw reader.error ?? PostProcessor.Failure() }
        return frames
    }

    private static func renderMixedM4A(
        sysComp: AVAsset,
        sysTracks: [AVAssetTrack],
        micComp: AVAsset,
        micTracks: [AVAssetTrack],
        micGain: Float,
        duckGains: [Float],
        to url: URL
    ) async throws {
        let sysReader = try AVAssetReader(asset: sysComp)
        let sysOut = AVAssetReaderAudioMixOutput(audioTracks: sysTracks, audioSettings: pcmSettings(channels: 2))
        sysOut.alwaysCopiesSampleData = false
        guard sysReader.canAdd(sysOut) else { throw PostProcessor.Failure() }
        sysReader.add(sysOut)

        let micReader = try AVAssetReader(asset: micComp)
        let micOut = AVAssetReaderAudioMixOutput(audioTracks: micTracks, audioSettings: pcmSettings(channels: 1))
        micOut.alwaysCopiesSampleData = false
        guard micReader.canAdd(micOut) else { throw PostProcessor.Failure() }
        micReader.add(micOut)

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let aacSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 160_000,
        ]
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw PostProcessor.Failure() }
        writer.add(input)

        guard sysReader.startReading(), micReader.startReading(), writer.startWriting() else {
            throw sysReader.error ?? micReader.error ?? writer.error ?? PostProcessor.Failure()
        }
        writer.startSession(atSourceTime: .zero)

        let chunkFrames = 4096
        var sysPool = PCMQueue(channels: 2, output: sysOut)
        var micPool = PCMQueue(channels: 1, output: micOut)
        let outFormat = makeStereoFloatFormat()
        guard let outFormat else { throw PostProcessor.Failure() }

        var frameOffset: Int64 = 0
        var scratch = [Float](repeating: 0, count: chunkFrames * 2)

        while true {
            let sysAvail = sysPool.ensure(frames: chunkFrames)
            let micAvail = micPool.ensure(frames: chunkFrames)
            let n = max(min(chunkFrames, max(sysAvail, micAvail)), 0)
            if n == 0 { break }

            for i in 0..<n {
                let sL: Float = i < sysAvail ? sysPool.sample(at: i, channel: 0) : 0
                let sR: Float = i < sysAvail ? sysPool.sample(at: i, channel: 1) : 0
                let m: Float = i < micAvail ? micPool.sample(at: i, channel: 0) : 0
                let globalFrame = Int(frameOffset) + i
                let gainIdx = min(globalFrame / hopSamples, max(duckGains.count - 1, 0))
                let duck = duckGains.isEmpty ? Float(1.0) : duckGains[gainIdx]
                let scaledMic = m * micGain * duck
                scratch[2 * i] = min(max(sL + scaledMic, -0.99), 0.99)
                scratch[2 * i + 1] = min(max(sR + scaledMic, -0.99), 0.99)
            }

            sysPool.consume(min(n, sysAvail))
            micPool.consume(min(n, micAvail))

            while !input.isReadyForMoreMediaData {
                if writer.status == .failed { throw writer.error ?? PostProcessor.Failure() }
                try await Task.sleep(nanoseconds: 2_000_000)
            }

            guard let sb = makeStereoSampleBuffer(from: scratch, frameCount: n, ptsFrame: frameOffset, format: outFormat) else {
                throw PostProcessor.Failure()
            }
            if !input.append(sb) {
                throw writer.error ?? PostProcessor.Failure()
            }
            frameOffset += Int64(n)
        }

        if sysReader.status == .failed { throw sysReader.error ?? PostProcessor.Failure() }
        if micReader.status == .failed { throw micReader.error ?? PostProcessor.Failure() }

        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed {
            throw writer.error ?? PostProcessor.Failure()
        }
    }

    private struct PCMQueue {
        let channels: Int
        let output: AVAssetReaderAudioMixOutput
        var buffer: [Float] = []
        var head = 0
        var exhausted = false

        var availableFrames: Int { (buffer.count - head) / channels }

        mutating func ensure(frames: Int) -> Int {
            while availableFrames < frames && !exhausted {
                guard let sb = output.copyNextSampleBuffer() else {
                    exhausted = true
                    break
                }
                guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
                var length = 0
                var ptr: UnsafeMutablePointer<Int8>?
                guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr) == noErr,
                      let ptr else { continue }
                let count = length / MemoryLayout<Float>.size
                ptr.withMemoryRebound(to: Float.self, capacity: count) { raw in
                    buffer.append(contentsOf: UnsafeBufferPointer(start: raw, count: count))
                }
            }
            return availableFrames
        }

        func sample(at frame: Int, channel: Int) -> Float {
            buffer[head + frame * channels + channel]
        }

        mutating func consume(_ frames: Int) {
            head += frames * channels
            if head > 65_536 {
                buffer.removeFirst(head)
                head = 0
            }
        }
    }

    private static func makeStereoFloatFormat() -> CMAudioFormatDescription? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &format
        )
        return format
    }

    private static func makeStereoSampleBuffer(
        from samples: [Float],
        frameCount: Int,
        ptsFrame: Int64,
        format: CMAudioFormatDescription
    ) -> CMSampleBuffer? {
        let byteCount = frameCount * 8
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &block
        ) == noErr, let block else { return nil }

        let copyStatus = samples.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        }
        guard copyStatus == noErr else { return nil }

        var sampleBuffer: CMSampleBuffer?
        let pts = CMTime(value: ptsFrame, timescale: Int32(sampleRate))
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: frameCount,
            presentationTimeStamp: pts,
            packetDescriptions: nil,
            sampleBufferOut: &sampleBuffer
        ) == noErr else { return nil }
        return sampleBuffer
    }
}
