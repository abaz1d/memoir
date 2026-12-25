import SwiftUI

/// Riwayat level suara selama merekam, dua jalur: suara rapat dan suara Anda.
///
/// Disimpan per ember `step` detik dalam ring buffer, jadi memorinya tetap berapa pun lama rekamannya.
/// Sengaja bukan ObservableObject (seperti `AudioLevel`): `TapeView` membacanya sendiri tiap frame.
final class LevelTape {
    enum Lane { case meeting, mic }

    static let step: Double = 0.12
    static let capacity = 256

    /// Ember terakhir yang terisi (posisi "sekarang" di ujung kanan pita).
    private(set) var latest = 0 {
        didSet { if latest != oldValue { latestAt = CFAbsoluteTimeGetCurrent() } }
    }
    /// Kapan `latest` terakhir maju; dipakai `TapeView` untuk meluncurkan pita dengan mulus.
    private(set) var latestAt: CFAbsoluteTime = 0
    private var stamps = [Int](repeating: -1, count: LevelTape.capacity)
    private var meeting = [Float](repeating: 0, count: LevelTape.capacity)
    private var mic = [Float](repeating: 0, count: LevelTape.capacity)

    static func index(at time: Double) -> Int { max(Int(time / step), 0) }

    /// Simpan level puncak pada detik `time` rekaman.
    func push(_ level: Float, lane: Lane, at time: Double) {
        let slot = prepare(Self.index(at: time))
        guard let slot else { return }
        switch lane {
        case .meeting: meeting[slot] = max(meeting[slot], level)
        case .mic: mic[slot] = max(mic[slot], level)
        }
    }

    /// Majukan pita walau tidak ada suara yang datang, supaya tidak tampak macet.
    func advance(to time: Double) {
        let index = Self.index(at: time)
        if index > latest { latest = index }
    }

    /// Level di satu ember; 0 bila kosong atau sudah tertimpa.
    func level(_ lane: Lane, at index: Int) -> Float {
        guard index >= 0 else { return 0 }
        let slot = index % Self.capacity
        guard stamps[slot] == index else { return 0 }
        return lane == .meeting ? meeting[slot] : mic[slot]
    }

    func reset() {
        latest = 0
        for slot in 0..<Self.capacity {
            stamps[slot] = -1
            meeting[slot] = 0
            mic[slot] = 0
        }
    }

    /// Siapkan ember untuk `index`. nil = sudah terlalu lama (embernya dipakai waktu yang lebih baru).
    private func prepare(_ index: Int) -> Int? {
        let slot = index % Self.capacity
        if stamps[slot] > index { return nil }
        if stamps[slot] != index {
            stamps[slot] = index
            meeting[slot] = 0
            mic[slot] = 0
        }
        if index > latest { latest = index }
        return slot
    }
}

/// Warna gelombang, diambil dari pendar tepi notch.
enum WaveInk {
    static let blue = Color(red: 0.24, green: 0.56, blue: 1)
    static let cyan = Color(red: 0.25, green: 0.85, blue: 0.95)
    static let violet = Color(red: 0.62, green: 0.40, blue: 1)
    static let coral = Color(red: 1, green: 0.40, blue: 0.52)
}

/// Rumus gerak gelombang; dipisah dari gambarnya supaya bisa dites.
enum WaveMotion {
    /// Bagian ember yang sudah berjalan, supaya pita mengalir mulus dan tidak melompat.
    static func slide(now: Double, latestAt: Double, step: Double) -> Double {
        min(max((now - latestAt) / step, 0), 1)
    }

    /// Mekar berurutan dari kiri ke kanan saat gelombang rekaman selesai dimuat.
    static func reveal(_ amount: Double, at position: Double) -> Double {
        let local = min(max(amount * 1.6 - position * 0.6, 0), 1)
        return 1 - pow(1 - local, 3)
    }

    /// Jatuh lalu memantul dua kali: 0 = masih di atas, 1 = tertancap.
    static func plant(_ progress: Double) -> Double {
        guard progress > 0 else { return 0 }
        guard progress < 1 else { return 1 }
        return 1 - abs(cos(progress * 2.5 * .pi)) * pow(1 - progress, 2.2)
    }

    /// Nilai di posisi pecahan `u`, dihaluskan dengan tetangganya: data per ember menjadi satu lengkungan cair.
    static func smooth(at u: Double, spread: Double = 1.15, _ sample: (Int) -> Double) -> Double {
        let center = Int(u.rounded(.down))
        var sum = 0.0
        var weights = 0.0
        for index in (center - 3)...(center + 4) {
            let distance = (Double(index) - u) / spread
            let weight = exp(-distance * distance)
            sum += sample(index) * weight
            weights += weight
        }
        return sum / weights
    }

    /// Meruncing ke 0 di kedua ujung.
    static func taper(_ x: Double, width: Double, left: Double, right: Double) -> Double {
        let a = min(max(x / max(left, 1), 0), 1)
        let b = min(max((width - x) / max(right, 1), 0), 1)
        return a * a * (3 - 2 * a) * b * b * (3 - 2 * b)
    }

    /// Bidang di antara tepi atas dan bawah, dengan lengkungan halus melewati titik-titiknya.
    static func ribbon(top: [CGPoint], bottom: [CGPoint]) -> Path {
        var path = Path()
        guard let first = top.first, let last = bottom.last else { return path }
        path.move(to: first)
        curve(&path, top)
        path.addLine(to: last)
        curve(&path, bottom.reversed())
        path.closeSubpath()
        return path
    }

    static func line(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        curve(&path, points)
        return path
    }

    private static func curve(_ path: inout Path, _ points: [CGPoint]) {
        guard points.count > 1 else { return }
        for index in 1..<points.count {
            let from = points[index - 1]
            let to = points[index]
            path.addQuadCurve(to: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), control: from)
        }
        path.addLine(to: points[points.count - 1])
    }
}

/// Gelombang langsung: tiga lapis cahaya yang mengalir dan saling menumpuk.
/// Ke atas = suara rapat, ke bawah = suara Anda; bendera = penanda momen.
/// Rekaman Offline hanya punya suara mic, jadi digambar simetris (`solo`).
/// Saat hening lapisannya menipis menjadi benang yang bergoyang pelan.
struct TapeView: View {
    let tape: LevelTape
    var solo = false
    var active = true
    var markers: [Marker] = []
    /// Lebar satu ember (0,12 detik) di layar.
    var pitch: CGFloat = 5
    var fps: Double = 40
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Layer {
        let colors: [Color]
        let scale: Double
        let wavelength: Double
        let speed: Double
        let phase: Double
    }

    private static let layers = [
        Layer(colors: [WaveInk.blue, WaveInk.cyan], scale: 1, wavelength: 0.021, speed: 1.5, phase: 0),
        Layer(colors: [WaveInk.violet, WaveInk.blue], scale: 0.8, wavelength: 0.029, speed: -1.9, phase: 2.1),
        Layer(colors: [WaveInk.coral, WaveInk.violet], scale: 0.56, wavelength: 0.037, speed: 2.4, phase: 4.2),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / (reduceMotion ? 6 : fps), paused: !active)) { ctx in
            Canvas { gc, size in
                draw(in: &gc, size: size, now: ctx.date.timeIntervalSinceReferenceDate)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(in gc: inout GraphicsContext, size: CGSize, now: Double) {
        let flagSpace: CGFloat = markers.isEmpty ? 0 : 8
        let mid = flagSpace + (size.height - flagSpace) / 2
        let width = Double(size.width)
        let reach = Double(max((size.height - flagSpace) / 2 - 3, 1))
        let slide = active && !reduceMotion ? WaveMotion.slide(now: now, latestAt: tape.latestAt, step: LevelTape.step) : 1
        let head = Double(tape.latest) + slide
        let time = reduceMotion ? 0 : now.truncatingRemainder(dividingBy: 3600)
        let small = size.height < 24

        // Lengkungan suara per titik, dipakai bersama oleh semua lapisan.
        let gap = small ? 2.0 : 4.0
        let count = max(Int(width / gap), 2)
        var xs = [Double]()
        var ups = [Double]()
        var downs = [Double]()
        for step in 0...count {
            let x = Double(step) * width / Double(count)
            let u = head - (width - x) / Double(pitch)
            let edge = WaveMotion.taper(x, width: width, left: width * 0.16, right: small ? 5 : 30)
            let up = WaveMotion.smooth(at: u) { Self.shaped(tape.level(solo ? .mic : .meeting, at: $0)) } * edge
            let down = solo ? up : WaveMotion.smooth(at: u) { Self.shaped(tape.level(.mic, at: $0)) } * edge
            xs.append(x)
            ups.append(up)
            downs.append(down)
        }

        let sway = min(reach * 0.14, 5)
        let start = CGPoint(x: 0, y: mid)
        let end = CGPoint(x: size.width, y: mid)
        var ribbons: [(Path, Path, GraphicsContext.Shading)] = []
        for layer in Self.layers {
            var top = [CGPoint]()
            var bottom = [CGPoint]()
            for index in xs.indices {
                let x = xs[index]
                let angle = x * layer.wavelength + time * layer.speed + layer.phase
                let edge = WaveMotion.taper(x, width: width, left: width * 0.16, right: 12)
                let level = max(ups[index], downs[index])
                // Hening: benang bergoyang. Bersuara: goyangannya mereda dan lapisannya mengembang.
                let drift = sin(angle) * sway * edge * (1 - 0.7 * level)
                let breath = 0.8 + 0.2 * sin(angle * 1.7 + layer.phase)
                let y = Double(mid) + drift
                top.append(CGPoint(x: x, y: y - 0.6 - ups[index] * reach * layer.scale * breath))
                bottom.append(CGPoint(x: x, y: y + 0.6 + downs[index] * reach * layer.scale * breath))
            }
            let tail = layer.colors[0].opacity(0)
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(stops: [.init(color: tail, location: 0),
                                 .init(color: layer.colors[0], location: 0.3),
                                 .init(color: layer.colors[1], location: 1)]),
                startPoint: start, endPoint: end)
            ribbons.append((WaveMotion.ribbon(top: top, bottom: bottom), WaveMotion.line(top), shading))
        }

        let strength = active ? 1 : 0.5
        if !small {
            gc.drawLayer { layer in
                layer.addFilter(.blur(radius: 9))
                layer.opacity = 0.45 * strength
                for (area, _, shading) in ribbons { layer.fill(area, with: shading) }
            }
        }
        gc.drawLayer { layer in
            // Cahaya yang bertumpuk jadi lebih terang, sampai hampir putih di bagian paling ramai.
            layer.blendMode = .plusLighter
            for (area, edge, shading) in ribbons {
                layer.opacity = 0.42 * strength
                layer.fill(area, with: shading)
                layer.opacity = 0.8 * strength
                layer.stroke(edge, with: shading, style: StrokeStyle(lineWidth: small ? 0.8 : 1.3, lineCap: .round))
            }
        }

        for marker in markers {
            let x = size.width - CGFloat(head - Double(LevelTape.index(at: marker.time))) * pitch
            guard x > 0, x < size.width else { continue }
            // Setengah detik pertama: bendera jatuh dari atas, memantul, dan meninggalkan kilau.
            let age = (head - Double(LevelTape.index(at: marker.time))) * LevelTape.step
            let landed = reduceMotion ? 1 : WaveMotion.plant(age / 0.45)
            let shine = reduceMotion ? 0 : max(1 - age / 0.9, 0)
            if shine > 0 {
                let spread = CGFloat(10 + 46 * (1 - shine))
                gc.drawLayer { layer in
                    layer.addFilter(.blur(radius: 6))
                    layer.fill(Path(ellipseIn: CGRect(x: x - spread / 2, y: mid - size.height * 0.5,
                                                      width: spread, height: size.height)),
                               with: .color(WaveInk.cyan.opacity(0.55 * shine)))
                }
            }
            var planted = gc
            planted.translateBy(x: 0, y: -size.height * CGFloat(1 - landed))
            var pole = Path()
            pole.move(to: CGPoint(x: x, y: 0))
            pole.addLine(to: CGPoint(x: x, y: size.height))
            planted.stroke(pole, with: .color(.white), lineWidth: 1.4)
            var flag = Path()
            flag.move(to: CGPoint(x: x, y: 0))
            flag.addLine(to: CGPoint(x: x + 8, y: 0))
            flag.addLine(to: CGPoint(x: x + 6, y: 3))
            flag.addLine(to: CGPoint(x: x + 8, y: 6))
            flag.addLine(to: CGPoint(x: x, y: 6))
            flag.closeSubpath()
            planted.fill(flag, with: .color(.white))
        }
    }

    /// Level masuk dalam skala dB, jadi bicara biasa pun sudah ±0,6. Dilengkungkan supaya naik-turunnya terbaca.
    private static func shaped(_ level: Float) -> Double {
        pow(Double(min(max(level, 0), 1)), 1.35)
    }
}
