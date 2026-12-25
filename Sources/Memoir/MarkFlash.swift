import AppKit
import QuartzCore

/// Gambar cahaya penanda momen. Dihitung sekali per piksel, lalu dipakai berulang tanpa blur atau gambar ulang.
enum CometTexture {
    private static let trail: [(at: Double, r: Double, g: Double, b: Double)] = [
        (0.00, 1.00, 0.36, 0.44), (0.34, 0.98, 0.45, 0.62), (0.58, 0.62, 0.42, 1.00),
        (0.80, 0.24, 0.58, 1.00), (0.93, 0.35, 0.88, 1.00), (1.00, 1.00, 1.00, 1.00),
    ]

    private static func color(_ t: Double) -> (Double, Double, Double) {
        guard let next = trail.firstIndex(where: { $0.at >= t }), next > 0 else { return (trail[0].r, trail[0].g, trail[0].b) }
        let a = trail[next - 1]
        let b = trail[next]
        let k = (t - a.at) / (b.at - a.at)
        return (a.r + (b.r - a.r) * k, a.g + (b.g - a.g) * k, a.b + (b.b - a.b) * k)
    }

    /// RGBA premultiplied, baris pertama = tepi luar layar. `moving` = komet berekor (kepala di kanan);
    /// bila tidak, cahaya rata sepanjang tepi.
    static func pixels(width: Int, height: Int, moving: Bool) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: width * height * 4)
        for x in 0..<width {
            let t = (Double(x) + 0.5) / Double(width)
            let (r, g, b) = color(moving ? t : 0.3 + t * 0.55)
            for y in 0..<height {
                let depth = (Double(y) + 0.5) / Double(height)
                // Kepala komet membulat: makin ke dalam, pendarnya berakhir makin awal.
                let nose = min((1 - t) / (0.008 + 0.2 * depth), 1)
                let along = moving ? pow(t, 1.25) * nose * nose * (3 - 2 * nose) : 1
                // Garis terang tipis di tepi, dengan pendar yang meluruh ke dalam. Ekornya makin tipis.
                let core = exp(-pow(depth / (moving ? 0.03 + 0.045 * t : 0.03), 2))
                let glow = (moving ? 0.35 + 0.4 * t : 0.45) * exp(-depth / (moving ? 0.12 + 0.2 * t : 0.17))
                let alpha = min(core + glow, 1) * along * pow(1 - depth, 1.4)
                let index = (y * width + x) * 4
                data[index] = UInt8(min(r * alpha, 1) * 255)
                data[index + 1] = UInt8(min(g * alpha, 1) * 255)
                data[index + 2] = UInt8(min(b * alpha, 1) * 255)
                data[index + 3] = UInt8(alpha * 255)
            }
        }
        return data
    }

    static func image(width: Int, height: Int, moving: Bool) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels(width: width, height: height, moving: moving)) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// Jalur komet: seberapa jauh kepalanya dari notch pada waktu 0...1.
enum CometPath {
    static func distance(at time: Double, total: Double) -> Double {
        total * (1 - pow(1 - min(max(time, 0), 1), 1.8))
    }
}

final class ScreenFlashWindow: NSWindow {
    // Agar jendela kilatan 1 layar penuh tidak digeser ke bawah menu bar/notch oleh macOS.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Penanda momen: dua komet keluar dari notch, menyusuri tepi layar ke kiri dan kanan, lalu bertemu di bawah.
///
/// Seluruhnya Core Animation: layer yang sama digeser oleh GPU, jadi tetap mulus walau aplikasinya sibuk merekam.
/// Jendelanya di bawah panel notch, tembus klik, dan tidak ikut terekam.
@MainActor
final class ScreenFlash {
    private static let thickness: CGFloat = 130
    private static let cometLength: CGFloat = 1250
    private static let duration: CFTimeInterval = 1.35

    /// Satu tepi layar yang dilewati komet; `start` = jarak tempuh dari notch sampai awal tepi ini.
    private struct Edge {
        let start: CGFloat
        let comet: CALayer
        let glow: CALayer
    }

    private var window: ScreenFlashWindow?
    private var edges: [Edge] = []
    private var total: CGFloat = 0
    private var size: CGSize = .zero
    private var token = 0
    private lazy var cometImage = CometTexture.image(width: 720, height: 130, moving: true)
    private lazy var glowImage = CometTexture.image(width: 256, height: 130, moving: false)

    /// Siapkan sebelum dipakai (saat rekaman mulai), supaya tanda pertama pun langsung muncul.
    func prepare(on screen: NSScreen) {
        let window = window ?? makeWindow()
        self.window = window
        if window.frame != screen.frame { window.setFrame(screen.frame, display: false) }
        if size != screen.frame.size { build(for: screen.frame.size) }
    }

    func show(on screen: NSScreen, belowWindowNumber notchWindowNumber: Int) {
        prepare(on: screen)
        guard let window else { return }
        token += 1
        let current = token
        window.order(.below, relativeTo: notchWindowNumber)
        run(comets: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((Self.duration + 0.1) * 1_000_000_000))
            guard let self, self.token == current else { return }
            self.window?.orderOut(nil)
        }
    }

    private func run(comets: Bool) {
        let steps = 48
        for edge in edges {
            edge.comet.removeAllAnimations()
            edge.glow.removeAllAnimations()

            // Seluruh tepi menyala lembut begitu cahayanya lewat, lalu padam.
            let reach = Double((edge.start + 200) / total)
            let glow = CAKeyframeAnimation(keyPath: "opacity")
            glow.values = [0, 0, 0.7, 0]
            glow.keyTimes = comets ? [0, NSNumber(value: reach * 0.45), NSNumber(value: reach * 0.45 + 0.22), 1] : [0, 0.01, 0.2, 1]
            glow.duration = Self.duration
            edge.glow.add(glow, forKey: "glow")

            guard comets else { continue }
            let move = CAKeyframeAnimation(keyPath: "position.x")
            move.values = (0...steps).map { step in
                CometPath.distance(at: Double(step) / Double(steps), total: Double(total)) - Double(edge.start)
            }
            move.calculationMode = .linear
            move.duration = Self.duration
            edge.comet.add(move, forKey: "move")
        }
    }

    /// Tiga tepi untuk sisi kanan (atas, samping, bawah), dan cerminannya untuk sisi kiri.
    private func build(for size: CGSize) {
        guard let root = window?.contentView?.layer else { return }
        self.size = size
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        edges = []
        let half = size.width / 2
        total = half + size.height + half + Self.cometLength

        for mirrored in [false, true] {
            let side = CALayer()
            side.frame = CGRect(origin: .zero, size: size)
            if mirrored { side.transform = CATransform3DMakeScale(-1, 1, 1) }
            root.addSublayer(side)
            addEdge(to: side, corner: CGPoint(x: half, y: size.height), length: half, angle: 0, start: 0)
            addEdge(to: side, corner: CGPoint(x: size.width, y: size.height), length: size.height, angle: -.pi / 2, start: half)
            addEdge(to: side, corner: CGPoint(x: size.width, y: 0), length: half, angle: .pi, start: half + size.height)
        }
    }

    /// Di dalam tiap tepi, sumbu x = arah jalan komet dan sisi atas = tepi layar.
    private func addEdge(to side: CALayer, corner: CGPoint, length: CGFloat, angle: CGFloat, start: CGFloat) {
        let strip = CALayer()
        strip.anchorPoint = CGPoint(x: 0, y: 1)
        strip.bounds = CGRect(x: 0, y: 0, width: length, height: Self.thickness)
        strip.position = corner
        strip.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        strip.masksToBounds = true

        let glow = CALayer()
        glow.contents = glowImage
        glow.frame = strip.bounds
        glow.opacity = 0
        strip.addSublayer(glow)

        let comet = CALayer()
        comet.contents = cometImage
        comet.anchorPoint = CGPoint(x: 1, y: 0)
        comet.bounds = CGRect(x: 0, y: 0, width: Self.cometLength, height: Self.thickness)
        // Diam di luar tepinya, jadi tidak terlihat sebelum dan sesudah animasi.
        comet.position = CGPoint(x: -20, y: 0)
        strip.addSublayer(comet)

        side.addSublayer(strip)
        edges.append(Edge(start: start, comet: comet, glow: glow))
    }

    private func makeWindow() -> ScreenFlashWindow {
        let window = ScreenFlashWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.sharingType = .none
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        window.contentView = view
        return window
    }
}
