import SwiftUI

struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in r: CGRect) -> Path {
        let total = topRadius + bottomRadius
        let scale = total > 0 ? min(1, min(r.height / total, (r.width / 2) / total)) : 1
        let topRad = topRadius * scale
        let bottomRad = bottomRadius * scale

        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addArc(center: CGPoint(x: r.maxX, y: r.minY + topRad), radius: topRad,
                 startAngle: .degrees(270), endAngle: .degrees(180), clockwise: true)
        p.addLine(to: CGPoint(x: r.maxX - topRad, y: r.maxY - bottomRad))
        p.addArc(center: CGPoint(x: r.maxX - topRad - bottomRad, y: r.maxY - bottomRad), radius: bottomRad,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + topRad + bottomRad, y: r.maxY))
        p.addArc(center: CGPoint(x: r.minX + topRad + bottomRad, y: r.maxY - bottomRad), radius: bottomRad,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + topRad, y: r.minY + topRad))
        p.addArc(center: CGPoint(x: r.minX, y: r.minY + topRad), radius: topRad,
                 startAngle: .degrees(0), endAngle: .degrees(270), clockwise: true)
        p.closeSubpath()
        return p
    }
}

/// Bentuk tab browser: sudut atas membulat, "kaki" cekung di bawah yang menyatu dengan panel.
struct BrowserTabShape: Shape {
    var foot: CGFloat = 8
    var top: CGFloat = 9
    var leftFoot = true
    var rightFoot = true

    func path(in r: CGRect) -> Path {
        let fl = leftFoot ? foot : 0
        let fr = rightFoot ? foot : 0
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        if leftFoot {
            p.addArc(center: CGPoint(x: r.minX, y: r.maxY - foot), radius: foot,
                     startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
        }
        p.addLine(to: CGPoint(x: r.minX + fl, y: r.minY + top))
        p.addArc(center: CGPoint(x: r.minX + fl + top, y: r.minY + top), radius: top,
                 startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX - fr - top, y: r.minY))
        p.addArc(center: CGPoint(x: r.maxX - fr - top, y: r.minY + top), radius: top,
                 startAngle: .degrees(270), endAngle: .degrees(360), clockwise: false)
        if rightFoot {
            p.addLine(to: CGPoint(x: r.maxX - fr, y: r.maxY - foot))
            p.addArc(center: CGPoint(x: r.maxX, y: r.maxY - foot), radius: foot,
                     startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        } else {
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        }
        p.closeSubpath()
        return p
    }
}

/// Panel konten di bawah tab; sudut atas yang bersinggungan dengan tab aktif di ujung dibuat siku.
struct PanelShape: Shape {
    var topLeft: CGFloat
    var topRight: CGFloat
    var bottom: CGFloat

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + topLeft, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - topRight, y: r.minY))
        if topRight > 0 {
            p.addArc(center: CGPoint(x: r.maxX - topRight, y: r.minY + topRight), radius: topRight,
                     startAngle: .degrees(270), endAngle: .degrees(360), clockwise: false)
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - bottom))
        p.addArc(center: CGPoint(x: r.maxX - bottom, y: r.maxY - bottom), radius: bottom,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + bottom, y: r.maxY))
        p.addArc(center: CGPoint(x: r.minX + bottom, y: r.maxY - bottom), radius: bottom,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + topLeft))
        if topLeft > 0 {
            p.addArc(center: CGPoint(x: r.minX + topLeft, y: r.minY + topLeft), radius: topLeft,
                     startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        }
        p.closeSubpath()
        return p
    }
}

/// Checkbox gaya macOS: kotak membulat, terisi biru dengan centang putih saat aktif.
struct CheckboxMark: View {
    var on: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(on ? Color.accentColor : Color.white.opacity(0.06))
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(on ? Color.clear : Color.white.opacity(0.35), lineWidth: 1)
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.white)
                .scaleEffect(on ? 1 : 0.4)
                .opacity(on ? 1 : 0)
        }
        .frame(width: 15, height: 15)
        .animation(.spring(response: 0.22, dampingFraction: 0.7), value: on)
    }
}

/// Berkedip pelan (untuk peringatan "mic masih mute").
struct Pulse: ViewModifier {
    var active: Bool
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(active && !reduceMotion && dim ? 0.35 : 1)
            .onAppear { syncAnimation() }
            .onChange(of: active) { _, _ in syncAnimation() }
            .onChange(of: reduceMotion) { _, _ in syncAnimation() }
    }

    private func syncAnimation() {
        if active && !reduceMotion {
            dim = false
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                dim = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.15)) { dim = false }
        }
    }
}

/// Satu sumber untuk semua animasi notch, supaya geraknya fluid & memantul seragam.
enum Motion {
    static let spring = Animation.spring(response: 0.34, dampingFraction: 0.76)

    /// Isi panel: muncul halus mengikuti container, hilang cepat tanpa delay terpisah agar sublayer SwiftUI tidak pernah tertinggal di opacity 0.
    static let panelContent = AnyTransition.asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)),
        removal: .opacity)

    static let phaseChange = AnyTransition.opacity

    static func slide(from edge: Edge) -> AnyTransition {
        .asymmetric(insertion: .move(edge: edge).combined(with: .opacity),
                    removal: .move(edge: edge).combined(with: .opacity))
    }
}

/// Latar belakang notch pure hitam (#000) dengan shadow luar gradasi khas Gemini:
/// ledakan 4 warna Google saat dibuka (~1,5 detik), lalu mengendap menjadi pendar fluida biru-ungu-koral-cyan.
struct NotchAuraBackground: View {
    var width: CGFloat
    var height: CGFloat
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    var topInset: CGFloat = 32
    var active: Bool
    var markFlash: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false
    @State private var settleTask: Task<Void, Never>?

    // Palet Gemini & 4 warna inti Google Sparkle.
    private static let geminiBlue = Color(red: 0x31 / 255.0, green: 0x86 / 255.0, blue: 0xFF / 255.0)
    private static let geminiViolet = Color(red: 0x9B / 255.0, green: 0x72 / 255.0, blue: 0xCB / 255.0)
    private static let geminiCoral = Color(red: 0xD9 / 255.0, green: 0x65 / 255.0, blue: 0x70 / 255.0)
    private static let geminiRed = Color(red: 0xFC / 255.0, green: 0x41 / 255.0, blue: 0x3D / 255.0)
    private static let geminiYellow = Color(red: 0xFF / 255.0, green: 0xE4 / 255.0, blue: 0x32 / 255.0)
    private static let geminiGreen = Color(red: 0x00 / 255.0, green: 0xB9 / 255.0, blue: 0x5C / 255.0)
    private static let geminiCyan = Color(red: 0x24 / 255.0, green: 0xC1 / 255.0, blue: 0xE0 / 255.0)

    /// Sapuan murni 4 warna inti Google saat kemunculan awal (& kilatan penanda momen).
    static let outerGradient = Gradient(stops: [
        .init(color: geminiBlue, location: 0.00),
        .init(color: geminiRed, location: 0.25),
        .init(color: geminiYellow, location: 0.50),
        .init(color: geminiGreen, location: 0.75),
        .init(color: geminiBlue, location: 1.00)
    ])

    /// Palet fluida Gemini setelah mengendap: biru, ungu, koral (#D96570), dan cyan.
    static let settledOuterGradient = Gradient(stops: [
        .init(color: geminiBlue, location: 0.00),
        .init(color: geminiViolet, location: 0.24),
        .init(color: geminiCoral, location: 0.44),
        .init(color: geminiViolet, location: 0.64),
        .init(color: geminiCyan, location: 0.82),
        .init(color: geminiBlue, location: 1.00)
    ])

    static let settledInnerGradient = Gradient(stops: [
        .init(color: geminiCyan, location: 0.00),
        .init(color: geminiBlue, location: 0.30),
        .init(color: geminiViolet, location: 0.60),
        .init(color: geminiCyan, location: 1.00)
    ])

    struct PhaseMetrics {
        let spinOuter: Double
        let spinInner: Double
        let cxOuter: Double
        let cyOuter: Double
        let cxInner: Double
        let cyInner: Double
        let outerOpacity: Double
        let innerOpacity: Double
        let burstOpacity: Double
        let calmOpacity: Double

        init(date: Date, reduceMotion: Bool, settled: Bool, markFlash: Bool) {
            let now = reduceMotion ? 0 : date.timeIntervalSinceReferenceDate
            spinOuter = NotchAuraBackground.cycleAngle(now, period: 3.6)
            spinInner = 2.0 * .pi - NotchAuraBackground.cycleAngle(now, period: 4.8)
            cxOuter = reduceMotion ? 0.5 : 0.5 + 0.05 * sin(NotchAuraBackground.cycleAngle(now, period: 5.2))
            cyOuter = reduceMotion ? 0.48 : 0.48 + 0.04 * cos(NotchAuraBackground.cycleAngle(now, period: 4.1))
            cxInner = reduceMotion ? 0.5 : 0.5 + 0.04 * cos(NotchAuraBackground.cycleAngle(now, period: 4.7))
            cyInner = reduceMotion ? 0.48 : 0.48 + 0.04 * sin(NotchAuraBackground.cycleAngle(now, period: 6.3))
            let waveOuter = reduceMotion ? 0.6 : (0.5 + 0.5 * sin(NotchAuraBackground.cycleAngle(now, period: 3.6)))
            let waveInner = reduceMotion ? 0.6 : (0.5 + 0.5 * sin(NotchAuraBackground.cycleAngle(now, period: 5.4) + 1.4))
            let boost = markFlash ? 0.18 : 0.0
            outerOpacity = min(0.56 + 0.24 * waveOuter + boost, 1.0)
            innerOpacity = min(0.46 + 0.24 * waveInner + boost, 1.0)
            burstOpacity = (reduceMotion || settled) ? 0.0 : 1.0
            calmOpacity = (reduceMotion || settled) ? 1.0 : 0.0
            self.waveOuter = waveOuter
            self.waveInner = waveInner
        }

        let waveOuter: Double
        let waveInner: Double
    }

    var body: some View {
        let shape = NotchShape(topRadius: topRadius, bottomRadius: bottomRadius)
        let glowW = max(width * 0.25, 1)
        let glowH = max(height * 0.25, 1)
        let smallShape = NotchShape(topRadius: topRadius * 0.25, bottomRadius: bottomRadius * 0.25)

        ZStack(alignment: .top) {
            // Aura tetap di dalam TimelineView; container hitam di luarnya supaya spring 60/120Hz tidak tercekik interval TimelineView.
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active || reduceMotion)) { ctx in
                let p = PhaseMetrics(date: ctx.date, reduceMotion: reduceMotion, settled: settled, markFlash: markFlash)

                // Render aura di resolusi 0.25x dalam buffer Metal tersendiri lalu upscale 4x (blur tetap halus, ringan di GPU).
                // Memakai fill + stroke agar lengkungan telinga atas (`topRadius`) juga memancarkan pendar penuh sampai tepi atas layar.
                ZStack {
                    auraLayer(shape: smallShape,
                              gradient: Self.outerGradient,
                              center: UnitPoint(x: p.cxOuter, y: p.cyOuter),
                              angle: p.spinOuter,
                              scaleX: 1.002 + 0.003 * p.waveOuter,
                              scaleY: 1.002 + 0.003 * p.waveOuter,
                              strokeWidth: 2.2,
                              blur: 2.7,
                              opacity: active ? p.outerOpacity * p.burstOpacity : 0)

                    auraLayer(shape: smallShape,
                              gradient: Self.outerGradient,
                              center: UnitPoint(x: p.cxInner, y: p.cyInner),
                              angle: p.spinInner,
                              scaleX: 1.001 + 0.002 * p.waveInner,
                              scaleY: 1.001 + 0.002 * p.waveInner,
                              strokeWidth: 0.9,
                              blur: 0.95,
                              opacity: active ? p.innerOpacity * p.burstOpacity : 0)

                    auraLayer(shape: smallShape,
                              gradient: Self.settledOuterGradient,
                              center: UnitPoint(x: p.cxOuter, y: p.cyOuter),
                              angle: p.spinOuter,
                              scaleX: 1.002 + 0.003 * p.waveOuter,
                              scaleY: 1.002 + 0.003 * p.waveOuter,
                              strokeWidth: 2.2,
                              blur: 2.8,
                              opacity: active ? p.outerOpacity * p.calmOpacity : 0)

                    auraLayer(shape: smallShape,
                              gradient: Self.settledInnerGradient,
                              center: UnitPoint(x: p.cxInner, y: p.cyInner),
                              angle: p.spinInner,
                              scaleX: 1.001 + 0.002 * p.waveInner,
                              scaleY: 1.001 + 0.002 * p.waveInner,
                              strokeWidth: 0.9,
                              blur: 0.95,
                              opacity: active ? p.innerOpacity * p.calmOpacity : 0)
                }
                .frame(width: glowW, height: glowH)
                .padding(22)
                .drawingGroup()
                .scaleEffect(4.0, anchor: .top)
                .offset(y: -88)
                .frame(width: width, height: height, alignment: .top)
            }
            .animation(.easeOut(duration: active ? 0.30 : 0.16).delay(active ? 0.07 : 0), value: active)

            // Dalam notch: pure hitam #000 polos tanpa warna, animasi penuh mengikuti Motion.spring layar.
            shape
                .fill(Color.black)
                .frame(width: width, height: height)

            // Umpan balik penanda momen: border gradasi mengikuti sudut rotasi shadow aura agar terasa continuity, tanpa garis di tepi atas kontainer.
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !markFlash || reduceMotion)) { ctx in
                let now = reduceMotion ? 0 : ctx.date.timeIntervalSinceReferenceDate
                let spin = Self.cycleAngle(now, period: 3.6)
                shape
                    .stroke(AngularGradient(gradient: Self.outerGradient,
                                            center: UnitPoint(x: 0.5, y: 0.48),
                                            angle: .radians(spin)),
                            lineWidth: 4.5)
                    .clipShape(shape)
                    .mask {
                        // Sisakan ~1.5pt di tepi paling atas agar garis rata bezel tetap bersih, sementara border naik sampai ke tepi atas layar.
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 1.5)
                            LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom)
                                .frame(height: 2)
                            Color.white
                        }
                    }
            }
            .frame(width: width, height: height)
            .opacity(markFlash ? 1 : 0)
            .animation(.easeOut(duration: 0.25), value: markFlash)
        }
        .frame(width: width, height: height, alignment: .top)
        .allowsHitTesting(false)
        .onAppear {
            if active && !reduceMotion { scheduleSettle() }
        }
        .onChange(of: active) { _, next in
            settleTask?.cancel()
            if next {
                if !reduceMotion { scheduleSettle() }
            } else {
                // Reset ke state awal hanya setelah aura selesai fade-out supaya penutupan tidak berkedip.
                settleTask = Task {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled else { return }
                    settled = false
                }
            }
        }
    }

    private func auraLayer(
        shape: NotchShape,
        gradient: Gradient,
        center: UnitPoint,
        angle: Double,
        scaleX: CGFloat,
        scaleY: CGFloat,
        strokeWidth: CGFloat,
        blur: CGFloat,
        opacity: Double
    ) -> some View {
        let style = AngularGradient(gradient: gradient, center: center, angle: .radians(angle))
        return ZStack {
            shape.fill(style)
            shape.stroke(style, style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round))
        }
        .scaleEffect(x: scaleX, y: scaleY, anchor: .center)
        .blur(radius: blur)
        .opacity(opacity)
    }

    private func scheduleSettle() {
        settleTask?.cancel()
        settleTask = Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, active else { return }
            withAnimation(.easeInOut(duration: 1.3)) {
                settled = true
            }
        }
    }

    static func cycleAngle(_ time: TimeInterval, period: TimeInterval) -> Double {
        (time.truncatingRemainder(dividingBy: period) / period) * 2.0 * .pi
    }
}

/// Garis lengkung di tepi paling atas layar (mengikuti sudut atas kiri/kanan layar bila ber-notch).
private struct TopScreenEdgeShape: Shape {
    var cornerRadius: CGFloat

    func path(in r: CGRect) -> Path {
        let rad = min(max(cornerRadius, 0), min(r.width * 0.5, r.height))
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + rad))
        if rad > 0 {
            p.addArc(center: CGPoint(x: r.minX + rad, y: r.minY + rad),
                     radius: rad,
                     startAngle: .degrees(180),
                     endAngle: .degrees(270),
                     clockwise: false)
        }
        p.addLine(to: CGPoint(x: r.maxX - rad, y: r.minY))
        if rad > 0 {
            p.addArc(center: CGPoint(x: r.maxX - rad, y: r.minY + rad),
                     radius: rad,
                     startAngle: .degrees(270),
                     endAngle: .degrees(360),
                     clockwise: false)
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        return p
    }
}

/// Pendar aura di sepanjang tepi atas layar (kiri & kanan panel notch) agar menyambung ke tepi kiri/kanan layar.
struct TopEdgeAuraView: View {
    @ObservedObject var model: RecorderModel
    var cornerRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false
    @State private var settleTask: Task<Void, Never>?

    private var active: Bool { model.expanded }
    private var markFlash: Bool { model.markFlash != nil }

    var body: some View {
        let edgeShape = TopScreenEdgeShape(cornerRadius: cornerRadius)
        let edgeHeight = max(cornerRadius + 16, 26)
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active || reduceMotion)) { ctx in
            let p = NotchAuraBackground.PhaseMetrics(date: ctx.date,
                                                     reduceMotion: reduceMotion,
                                                     settled: settled,
                                                     markFlash: markFlash)
            let outerStroke = StrokeStyle(lineWidth: 16, lineCap: .round, lineJoin: .round)
            let innerStroke = StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
            let center = UnitPoint(x: p.cxOuter, y: 2.8)

            ZStack {
                edgeShape
                    .stroke(AngularGradient(gradient: NotchAuraBackground.outerGradient,
                                            center: center,
                                            angle: .radians(p.spinOuter)),
                            style: outerStroke)
                    .blur(radius: 14)
                    .opacity(active ? p.outerOpacity * p.burstOpacity : 0)

                edgeShape
                    .stroke(AngularGradient(gradient: NotchAuraBackground.outerGradient,
                                            center: center,
                                            angle: .radians(p.spinInner)),
                            style: innerStroke)
                    .blur(radius: 4.5)
                    .opacity(active ? p.innerOpacity * p.burstOpacity : 0)

                edgeShape
                    .stroke(AngularGradient(gradient: NotchAuraBackground.settledOuterGradient,
                                            center: center,
                                            angle: .radians(p.spinOuter)),
                            style: outerStroke)
                    .blur(radius: 14)
                    .opacity(active ? p.outerOpacity * p.calmOpacity : 0)

                edgeShape
                    .stroke(AngularGradient(gradient: NotchAuraBackground.settledInnerGradient,
                                            center: center,
                                            angle: .radians(p.spinInner)),
                            style: innerStroke)
                    .blur(radius: 4.5)
                    .opacity(active ? p.innerOpacity * p.calmOpacity : 0)
            }
            .frame(height: edgeHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .mask {
                // Pertahankan penuh di tepi atas layar, lalu meluruh halus di ujung lengkungan sudut kiri/kanan.
                LinearGradient(stops: [
                    .init(color: .white, location: 0),
                    .init(color: .white, location: 0.38),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
        }
        .animation(.easeOut(duration: active ? 0.30 : 0.16).delay(active ? 0.07 : 0), value: active)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            if active && !reduceMotion { scheduleSettle() }
        }
        .onChange(of: active) { _, next in
            settleTask?.cancel()
            if next {
                if !reduceMotion { scheduleSettle() }
            } else {
                settleTask = Task {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled else { return }
                    settled = false
                }
            }
        }
    }

    private func scheduleSettle() {
        settleTask?.cancel()
        settleTask = Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, active else { return }
            withAnimation(.easeInOut(duration: 1.3)) { settled = true }
        }
    }
}
