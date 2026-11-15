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

    func body(content: Content) -> some View {
        content
            .opacity(active && dim ? 0.35 : 1)
            .animation(active ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default, value: dim)
            .onAppear { dim = true }
    }
}

/// Satu sumber untuk semua animasi notch, supaya geraknya seragam.
enum Motion {
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.86)

    /// Isi panel: muncul sesudah notch mulai melebar, hilang cepat saat menutup.
    static let panelContent = AnyTransition.asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)),
        removal: .opacity)

    static let phaseChange = AnyTransition.opacity

    static func slide(from edge: Edge) -> AnyTransition {
        .asymmetric(insertion: .move(edge: edge).combined(with: .opacity),
                    removal: .move(edge: edge).combined(with: .opacity))
    }
}
