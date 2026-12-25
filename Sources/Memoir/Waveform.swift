import AVFoundation
import SwiftUI

/// Menampung level per potongan waktu menjadi sejumlah batang tetap (nilai tertinggi yang dipakai).
struct PeakBinner {
    private(set) var bins: [Float]
    private let duration: Double

    init(count: Int, duration: Double) {
        bins = [Float](repeating: 0, count: max(count, 1))
        self.duration = max(duration, 0.001)
    }

    mutating func add(_ value: Float, at time: Double) {
        guard time >= 0 else { return }
        let index = min(Int(time / duration * Double(bins.count)), bins.count - 1)
        bins[index] = max(bins[index], value)
    }

    /// Batang 0...1 relatif terhadap bagian paling keras, supaya rekaman pelan pun tetap terbaca.
    var normalized: [Float] {
        guard let top = bins.max(), top > 0 else { return bins }
        return bins.map { pow($0 / top, 0.75) }
    }

    /// Ringkas `source` menjadi `count` batang untuk lebar yang tersedia.
    static func resample(_ source: [Float], to count: Int) -> [Float] {
        guard !source.isEmpty, count > 0 else { return [] }
        return (0..<count).map { index in
            let from = index * source.count / count
            let to = max((index + 1) * source.count / count, from + 1)
            return source[from..<min(to, source.count)].max() ?? 0
        }
    }
}

/// Membaca gelombang suara rekaman, satu file per satu waktu, lalu menyimpannya di Caches.
/// File yang sama tidak pernah dibaca ulang selama isinya tidak berubah.
actor WaveformLoader {
    static let shared = WaveformLoader()
    static let resolution = 200

    private var memory: [String: [Float]] = [:]

    func peaks(for url: URL) async -> [Float]? {
        guard RecorderModel.playableExtensions.contains(url.pathExtension.lowercased()),
              let key = Self.key(for: url) else { return nil }
        if let known = memory[key] { return known }
        if let saved = Self.load(key) {
            memory[key] = saved
            return saved
        }
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0,
              let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty,
              !Task.isCancelled else { return nil }
        // Bisa saja sudah diisi permintaan lain selagi menunggu di atas.
        if let known = memory[key] { return known }
        guard let result = Self.decode(asset, tracks: tracks, duration: duration) else { return nil }
        memory[key] = result
        Self.save(result, key)
        return result
    }

    private static func decode(_ asset: AVURLAsset, tracks: [AVAssetTrack], duration: Double) -> [Float]? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let rate = 8000.0
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var binner = PeakBinner(count: resolution, duration: duration)
        let chunk = 160   // 20 ms
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                return nil
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var samples = [Int16](repeating: 0, count: length / 2)
            guard !samples.isEmpty,
                  CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: samples.count * 2,
                                             destination: &samples) == kCMBlockBufferNoErr else { continue }
            let start = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            var offset = 0
            while offset < samples.count {
                let end = min(offset + chunk, samples.count)
                var sum: Float = 0
                for index in offset..<end {
                    let value = Float(samples[index]) / 32768
                    sum += value * value
                }
                binner.add((sum / Float(end - offset)).squareRoot(), at: start + Double(offset) / rate)
                offset = end
            }
        }
        return reader.status == .completed ? binner.normalized : nil
    }

    // MARK: Simpanan di Caches

    private static let folder: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Memoir/waveforms", isDirectory: true)
    }()

    /// Kunci ikut ukuran dan waktu ubah, jadi file yang dipotong/diganti dibaca ulang.
    private static func key(for url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
        let stamp = values.contentModificationDate?.timeIntervalSince1970 ?? 0
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in "\(url.path)|\(values.fileSize ?? 0)|\(stamp)".utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    private static func load(_ key: String) -> [Float]? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(key + ".json")) else { return nil }
        return try? JSONDecoder().decode([Float].self, from: data)
    }

    private static func save(_ peaks: [Float], _ key: String) {
        guard let data = try? JSONEncoder().encode(peaks) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(key + ".json"), options: .atomic)
    }
}

/// Gelombang satu rekaman sebagai siluet halus. Mekar dari kiri saat dimuat; bagian yang sudah
/// diputar menyala berwarna, dan sekitar posisi putar sedikit membesar.
struct WaveformView: View {
    var peaks: [Float]?
    /// 0...1; nil = tidak sedang diputar.
    var progress: Double?
    /// Posisi penanda 0...1.
    var marks: [Double] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reveal = 0.0

    var body: some View {
        WaveformCanvas(peaks: peaks ?? [0], playing: progress != nil, progress: progress ?? 0, reveal: reveal, marks: marks)
            .animation(reduceMotion ? nil : .linear(duration: 0.2), value: progress)
            .onAppear(perform: show)
            .onChange(of: peaks) { show() }
            .accessibilityHidden(true)
    }

    private func show() {
        guard peaks != nil, reveal == 0 else { return }
        withAnimation(reduceMotion ? nil : .linear(duration: 0.75)) { reveal = 1 }
    }
}

private struct WaveformCanvas: View, Animatable {
    let peaks: [Float]
    let playing: Bool
    var progress: Double
    var reveal: Double
    let marks: [Double]

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, reveal) }
        set {
            progress = newValue.first
            reveal = newValue.second
        }
    }

    var body: some View {
        Canvas { gc, size in draw(in: &gc, size: size) }
    }

    private func draw(in gc: inout GraphicsContext, size: CGSize) {
        let flagSpace: CGFloat = marks.isEmpty ? 0 : 7
        let mid = flagSpace + (size.height - flagSpace) / 2
        let width = Double(size.width)
        let reach = Double(max((size.height - flagSpace) / 2 - 1.5, 1))
        let bins = PeakBinner.resample(peaks, to: min(max(Int(width / 5), 2), max(peaks.count, 2))).map(Double.init)
        let count = max(Int(width / 2.5), 2)
        let headX = width * progress

        var top = [CGPoint]()
        var bottom = [CGPoint]()
        for step in 0...count {
            let x = Double(step) * width / Double(count)
            let u = x / width * Double(bins.count - 1)
            let value = WaveMotion.smooth(at: u, spread: 0.75) { $0 >= 0 && $0 < bins.count ? bins[$0] : 0 }
            let distance = (x - headX) / 16
            let swell = playing && progress > 0 ? 1 + 0.22 * exp(-distance * distance) : 1
            let level = min(value * swell, 1) * WaveMotion.reveal(reveal, at: x / width)
                * WaveMotion.taper(x, width: width, left: 6, right: 6)
            top.append(CGPoint(x: x, y: Double(mid) - 0.7 - level * reach))
            bottom.append(CGPoint(x: x, y: Double(mid) + 0.7 + level * reach))
        }
        let shape = WaveMotion.ribbon(top: top, bottom: bottom)

        if playing {
            gc.fill(shape, with: .color(.white.opacity(0.26)))
            if headX > 0.5 {
                let light = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [WaveInk.blue, WaveInk.violet, WaveInk.coral]),
                    startPoint: CGPoint(x: 0, y: mid), endPoint: CGPoint(x: headX, y: Double(mid)))
                let played = Path(CGRect(x: -10, y: -10, width: headX + 10, height: Double(size.height) + 20))
                gc.drawLayer { layer in
                    layer.clip(to: played)
                    layer.addFilter(.blur(radius: 7))
                    layer.opacity = 0.55
                    layer.fill(shape, with: light)
                }
                gc.drawLayer { layer in
                    layer.clip(to: played)
                    layer.fill(shape, with: light)
                }
                var needle = Path()
                needle.move(to: CGPoint(x: headX, y: Double(flagSpace) + 2))
                needle.addLine(to: CGPoint(x: headX, y: Double(size.height) - 2))
                gc.stroke(needle, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        } else {
            let calm = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [.white.opacity(0.95), .white.opacity(0.6)]),
                startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: size.width, y: 0))
            gc.fill(shape, with: calm)
        }

        for mark in marks {
            let x = min(max(CGFloat(mark), 0), 1) * max(size.width - 8, 1)
            var flag = Path()
            flag.addRect(CGRect(x: x, y: 0, width: 1.4, height: size.height))
            flag.move(to: CGPoint(x: x, y: 0))
            flag.addLine(to: CGPoint(x: x + 7, y: 0))
            flag.addLine(to: CGPoint(x: x + 5.5, y: 2.5))
            flag.addLine(to: CGPoint(x: x + 7, y: 5))
            flag.addLine(to: CGPoint(x: x, y: 5))
            flag.closeSubpath()
            gc.fill(flag, with: .color(.white))
        }
    }
}
