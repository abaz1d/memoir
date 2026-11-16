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
    private static let settledOuterGradient = Gradient(stops: [
        .init(color: geminiBlue, location: 0.00),
        .init(color: geminiViolet, location: 0.24),
        .init(color: geminiCoral, location: 0.44),
        .init(color: geminiViolet, location: 0.64),
        .init(color: geminiCyan, location: 0.82),
        .init(color: geminiBlue, location: 1.00)
    ])

    private static let settledInnerGradient = Gradient(stops: [
        .init(color: geminiCyan, location: 0.00),
        .init(color: geminiBlue, location: 0.30),
        .init(color: geminiViolet, location: 0.60),
        .init(color: geminiCyan, location: 1.00)
    ])

    var body: some View {
        let shape = NotchShape(topRadius: topRadius, bottomRadius: bottomRadius)
        let glowW = max(width * 0.25, 1)
        let glowH = max(height * 0.25, 1)
        let smallShape = NotchShape(topRadius: topRadius * 0.25, bottomRadius: bottomRadius * 0.25)

        ZStack(alignment: .top) {
            // Aura tetap di dalam TimelineView; container hitam di luarnya supaya spring 60/120Hz tidak tercekik interval TimelineView.
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active || reduceMotion)) { ctx in
                // Normalisasi fase ke [0, 2π) agar shader Metal tidak kehilangan presisi Float32.
                let now = reduceMotion ? 0 : ctx.date.timeIntervalSinceReferenceDate
                let spinOuter = Self.cycleAngle(now, period: 3.6)
                let spinInner = 2.0 * .pi - Self.cycleAngle(now, period: 4.8)

                // Pusat gradasi mengorbit halus agar pendarnya hidup tapi tetap simetris di kedua sisi notch.
                let cxOuter = reduceMotion ? 0.5 : 0.5 + 0.05 * sin(Self.cycleAngle(now, period: 5.2))
                let cyOuter = reduceMotion ? 0.48 : 0.48 + 0.04 * cos(Self.cycleAngle(now, period: 4.1))
                let cxInner = reduceMotion ? 0.5 : 0.5 + 0.04 * cos(Self.cycleAngle(now, period: 4.7))
                let cyInner = reduceMotion ? 0.48 : 0.48 + 0.04 * sin(Self.cycleAngle(now, period: 6.3))

                let waveOuter = reduceMotion ? 0.6 : (0.5 + 0.5 * sin(Self.cycleAngle(now, period: 3.6)))
                let waveInner = reduceMotion ? 0.6 : (0.5 + 0.5 * sin(Self.cycleAngle(now, period: 5.4) + 1.4))
                let boost = markFlash ? 0.18 : 0.0
                let outerOpacity = min(0.56 + 0.24 * waveOuter + boost, 1.0)
                let innerOpacity = min(0.46 + 0.24 * waveInner + boost, 1.0)
                let burstOpacity = (reduceMotion || settled) ? 0.0 : 1.0
                let calmOpacity = (reduceMotion || settled) ? 1.0 : 0.0

                // Render aura di resolusi 0.25x dalam buffer Metal tersendiri lalu upscale 4x (blur tetap halus, ringan di GPU).
                ZStack {
                    // Fase muncul: 4 warna inti Google (#3186FF, #FC413D, #FFE432, #00B95C).
                    smallShape
                        .fill(AngularGradient(gradient: Self.outerGradient,
                                              center: UnitPoint(x: cxOuter, y: cyOuter),
                                              angle: .radians(spinOuter)))
                        .scaleEffect(x: 1.032 + 0.014 * waveOuter,
                                     y: 1.024 + 0.010 * waveOuter,
                                     anchor: .top)
                        .blur(radius: 5.2)
                        .opacity(active ? outerOpacity * burstOpacity : 0)

                    smallShape
                        .fill(AngularGradient(gradient: Self.outerGradient,
                                              center: UnitPoint(x: cxInner, y: cyInner),
                                              angle: .radians(spinInner)))
                        .scaleEffect(x: 1.012 + 0.008 * waveInner,
                                     y: 1.012 + 0.008 * waveInner,
                                     anchor: .top)
                        .blur(radius: 2.1)
                        .opacity(active ? innerOpacity * burstOpacity : 0)

                    // Fase mengendap: pendar fluida Gemini biru-ungu-koral-cyan.
                    smallShape
                        .fill(AngularGradient(gradient: Self.settledOuterGradient,
                                              center: UnitPoint(x: cxOuter, y: cyOuter),
                                              angle: .radians(spinOuter)))
                        .scaleEffect(x: 1.032 + 0.014 * waveOuter,
                                     y: 1.024 + 0.010 * waveOuter,
                                     anchor: .top)
                        .blur(radius: 5.5)
                        .opacity(active ? outerOpacity * calmOpacity : 0)

                    smallShape
                        .fill(AngularGradient(gradient: Self.settledInnerGradient,
                                              center: UnitPoint(x: cxInner, y: cyInner),
                                              angle: .radians(spinInner)))
                        .scaleEffect(x: 1.011 + 0.008 * waveInner,
                                     y: 1.011 + 0.008 * waveInner,
                                     anchor: .top)
                        .blur(radius: 2.25)
                        .opacity(active ? innerOpacity * calmOpacity : 0)
                }
                .frame(width: glowW, height: glowH)
                .padding(18)
                // Masking vertikal di koordinat 0.25x (top smallShape di y = 18): tepi paling atas bersih (1pt), lalu meruncing halus mengikuti lengkungan topRadius kontainer.
                .mask {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 18.25)
                        LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom)
                            .frame(height: 2.5)
                        Color.white
                    }
                }
                .drawingGroup()
                .scaleEffect(4.0, anchor: .top)
                .offset(y: -72)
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
                        // Sisakan ~2.5pt di tepi paling atas agar garis rata bezel tetap bersih, sementara border naik penuh ke lengkungan atas.
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 2.5)
                            LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom)
                                .frame(height: active ? 8 : 4)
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
