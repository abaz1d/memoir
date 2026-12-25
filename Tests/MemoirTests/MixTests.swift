import AVFoundation
import XCTest
@testable import Memoir

final class MixTests: XCTestCase {
    func testMicStemURLForVideo() {
        let url = URL(fileURLWithPath: "/tmp/Rec/Memoir 2026-12-02 14.30.00 · Weekly.mp4")
        XCTAssertEqual(PostProcessor.micStemURL(for: url).path, "/tmp/Rec/Memoir 2026-12-02 14.30.00 · Weekly (mic).m4a")
    }

    func testMicStemURLDropsAudioSuffix() {
        let url = URL(fileURLWithPath: "/tmp/Rec/Memoir 2026-12-02 14.30.00 (audio).m4a")
        XCTAssertEqual(PostProcessor.micStemURL(for: url).path, "/tmp/Rec/Memoir 2026-12-02 14.30.00 (mic).m4a")
    }

    func testMicMixGainTitles() {
        XCTAssertEqual(MicMixGain.allCases.map(\.title), ["50%", "100%", "150%", "200%"])
        XCTAssertEqual(MicMixGain.normal.rawValue, 1.0)
    }

    func testMixSettingsGainDefaultsAndFallback() {
        let defaults = UserDefaults.standard
        let old = defaults.object(forKey: MixSettings.micGainKey)
        defer { defaults.set(old, forKey: MixSettings.micGainKey) }

        defaults.removeObject(forKey: MixSettings.micGainKey)
        XCTAssertEqual(MixSettings.micGain, 1.0)

        defaults.set(1.5, forKey: MixSettings.micGainKey)
        XCTAssertEqual(MixSettings.micGain, 1.5)

        // Nilai tak dikenal jatuh ke 100%, bukan menghasilkan penguatan aneh.
        defaults.set(7.0, forKey: MixSettings.micGainKey)
        XCTAssertEqual(MixSettings.micGain, 1.0)
    }

    func testFinalizeTabMergesPartVideoAndMicMovIntoSingleMP4() async throws {
        let defaults = UserDefaults.standard
        let oldStem = defaults.object(forKey: MixSettings.keepMicStemKey)
        defaults.set(false, forKey: MixSettings.keepMicStemKey)
        defer { defaults.set(oldStem, forKey: MixSettings.keepMicStemKey) }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("memoir-mixtest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let tabMP4 = dir.appendingPathComponent("tab.mp4")
        let tabPart = dir.appendingPathComponent("memoir-tab.part")
        let micMov = dir.appendingPathComponent("memoir-mic.mov")
        try await Self.writeSampleMedia(to: tabMP4, fileType: .mp4, includeVideo: true)
        try FileManager.default.moveItem(at: tabMP4, to: tabPart)
        try await Self.writeSampleMedia(to: micMov, fileType: .mov, includeVideo: false)

        let base = dir.appendingPathComponent("Memoir 2026-12-04 09.09.15 · Meeting")
        let files = await PostProcessor.finalizeTab(tab: tabPart, ext: "mp4", mic: micMov, micOffset: 0, base: base)

        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files.first?.lastPathComponent, "Memoir 2026-12-04 09.09.15 · Meeting.mp4")
        XCTAssertTrue(FileManager.default.fileExists(atPath: files[0].path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tabPart.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: micMov.path))

        let asset = AVURLAsset(url: files[0])
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 1)
    }

    private static func writeSampleMedia(to url: URL, fileType: AVFileType, includeVideo: Bool) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: fileType)
        var videoInput: AVAssetWriterInput?
        var adaptor: AVAssetWriterInputPixelBufferAdaptor?
        if includeVideo {
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 64,
                AVVideoHeightKey: 64,
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            let pbAdaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 64,
                kCVPixelBufferHeightKey as String: 64,
            ])
            writer.add(input)
            videoInput = input
            adaptor = pbAdaptor
        }
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ]
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        writer.add(audioInput)

        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        if let videoInput, let adaptor {
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &pb)
            if let pb {
                adaptor.append(pb, withPresentationTime: .zero)
                adaptor.append(pb, withPresentationTime: CMTime(value: 1, timescale: 2))
            }
            videoInput.markAsFinished()
        }

        if let sample = makeAudioSample(sampleRate: 48_000, frames: 24_000, amplitude: 0) {
            audioInput.append(sample)
        }
        audioInput.markAsFinished()

        await writer.finishWriting()
        if writer.status != .completed {
            throw writer.error ?? PostProcessor.Failure()
        }
    }

    func testBleedDetectionFindsLagAndDucksBleedWhilePreservingUserSpeech() {
        // Simulasi 6 detik @ 100 fps (10ms/frame):
        // - Sumber (tab) bicara pada 0.5..2.0s dan 3.5..4.5s
        // - Mic menangkap bocoran speaker (0.45×) terlambat 30 frame (300ms) + suara pengguna sendiri (0.50) di 2.2..3.0s
        let n = 600
        var tab = [Float](repeating: 0.001, count: n)
        var mic = [Float](repeating: 0.001, count: n)
        for i in 50..<200 { tab[i] = 0.25 }
        for i in 350..<450 { tab[i] = 0.25 }
        for i in 0..<n {
            let src = i >= 30 ? tab[i - 30] : 0
            mic[i] = max(mic[i], src * 0.45)
        }
        for i in 220..<300 { mic[i] = 0.50 }

        let match = AudioBleedSuppressor.detectBleed(tabRMS: tab, micRMS: mic)
        XCTAssertNotNil(match)
        XCTAssertEqual(match?.lagFrames, 30)
        XCTAssertEqual(Double(match?.bleedRatio ?? 0), 0.45, accuracy: 0.05)

        let curve = AudioBleedSuppressor.duckingCurve(
            tabRMS: tab, micRMS: mic,
            lagFrames: match!.lagFrames, bleedRatio: match!.bleedRatio
        )
        XCTAssertEqual(curve.count, n)
        // Di tengah bocoran speaker (1.2s..1.8s -> frame 120..180): mic harus diredam (< 0.15).
        XCTAssertLessThan(curve[150], 0.15)
        // Di tengah suara pengguna sendiri (2.5s -> frame 250): mic harus terbuka penuh (> 0.9).
        XCTAssertGreaterThan(curve[250], 0.9)
    }

    func testBleedDetectionSkipsUncorrelatedHeadphoneMic() {
        let n = 600
        var tab = [Float](repeating: 0.001, count: n)
        var mic = [Float](repeating: 0.001, count: n)
        for i in 50..<150 { tab[i] = 0.25 }
        for i in 250..<350 { tab[i] = 0.25 }
        for i in 450..<550 { mic[i] = 0.35 }

        XCTAssertNil(AudioBleedSuppressor.detectBleed(tabRMS: tab, micRMS: mic))
    }

    func testEndToEndMixSuppressesSpeakerBleedInMergedM4A() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("memoir-bleed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 4 detik audio tab (burst di 0.5..2.0s) dan mic (bocoran 0.5× bergeser +200ms).
        let tabURL = dir.appendingPathComponent("tab.m4a")
        let micURL = dir.appendingPathComponent("mic.mov")
        try await Self.writeSineBursts(to: tabURL, fileType: .m4a, bursts: [(0.5, 2.0, 0.35)], totalSeconds: 4.0)
        try await Self.writeSineBursts(to: micURL, fileType: .mov, bursts: [(0.7, 2.2, 0.18), (2.7, 3.4, 0.40)], totalSeconds: 4.0)

        let tabAsset = AVURLAsset(url: tabURL)
        let micAsset = AVURLAsset(url: micURL)
        let tabTracks = try await tabAsset.loadTracks(withMediaType: .audio)
        let micTracks = try await micAsset.loadTracks(withMediaType: .audio)
        let outURL = dir.appendingPathComponent("mixed.m4a")

        let usedDucking = try await AudioBleedSuppressor.mixIfBleedDetected(
            system: tabTracks, mic: [], lateMic: micTracks, lateShift: .zero, micGain: 1.0, to: outURL
        )
        XCTAssertTrue(usedDucking)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outURL.path))
        let outDur = try await AVURLAsset(url: outURL).load(.duration).seconds
        XCTAssertGreaterThan(outDur, 3.8)
    }

    private static func writeSineBursts(to url: URL, fileType: AVFileType, bursts: [(Double, Double, Float)], totalSeconds: Double) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: fileType)
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 96_000,
        ]
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        let totalFrames = Int(totalSeconds * 48_000)
        var samples = [Int16](repeating: 0, count: totalFrames)
        for (start, end, amp) in bursts {
            let s0 = max(0, Int(start * 48_000))
            let s1 = min(totalFrames, Int(end * 48_000))
            for i in s0..<s1 {
                let v = sin(2.0 * .pi * 440.0 * Double(i) / 48_000.0) * Double(amp)
                samples[i] = Int16(max(-32767, min(32767, v * 32767.0)))
            }
        }
        if let sb = makePCM16Sample(samples: samples, sampleRate: 48_000) {
            input.append(sb)
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? PostProcessor.Failure() }
    }

    private static func makeAudioSample(sampleRate: Float64, frames: Int, amplitude: Float) -> CMSampleBuffer? {
        let samples = [Int16](repeating: Int16(amplitude * 32767), count: frames)
        return makePCM16Sample(samples: samples, sampleRate: sampleRate)
    }

    private static func makePCM16Sample(samples: [Int16], sampleRate: Float64) -> CMSampleBuffer? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        guard let format else { return nil }
        let byteCount = samples.count * 2
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: byteCount,
                                           blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                           dataLength: byteCount, flags: 0, blockBufferOut: &block)
        guard let block else { return nil }
        _ = samples.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format,
            sampleCount: samples.count, presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample
        )
        return sample
    }
}
