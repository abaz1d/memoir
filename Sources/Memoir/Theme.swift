import SwiftUI

/// Token tampilan Memoir: satu sumber untuk garis tepi, permukaan, kilau tombol, dan umpan balik tombol.
enum Theme {
    /// Tambahan radius & kecerahan kartu, supaya terbaca jelas di atas panel hitam pekat.
    static let cardRounding: CGFloat = 5
    static let cardLift: Double = 0.04
    /// Garis tepi tipis pada permukaan, kartu, dan tombol bulat.
    static let hairline = Color.white.opacity(0.08)
    static let hairlineWidth: CGFloat = 0.5
    /// Kilau halus di bagian atas tombol berwarna supaya tidak terlihat datar.
    static let sheen = LinearGradient(colors: [Color.white.opacity(0.13), Color.white.opacity(0)],
                                      startPoint: .top, endPoint: .center)
}

extension View {
    /// Kartu di atas panel hitam: isi abu gelap tanpa garis tepi, sudut besar.
    func surface(_ radius: CGFloat = 9, fill: Double = 0.05) -> some View {
        background(RoundedRectangle(cornerRadius: radius + Theme.cardRounding, style: .continuous)
            .fill(Color.white.opacity(fill + Theme.cardLift)))
    }

    /// Garis tepi tipis saja (untuk elemen yang latarnya sudah diatur sendiri).
    func hairline<S: InsettableShape>(_ shape: S) -> some View {
        overlay(shape.strokeBorder(Theme.hairline, lineWidth: Theme.hairlineWidth).allowsHitTesting(false))
    }

    /// Kilau halus di atas tombol berwarna.
    func sheen<S: Shape>(_ shape: S) -> some View {
        overlay(shape.fill(Theme.sheen).allowsHitTesting(false))
    }

    /// Judul bagian: huruf kapital kecil dengan jarak huruf.
    func sectionHeaderStyle() -> some View {
        font(.system(size: 9, weight: .semibold))
            .tracking(0.6)
            .foregroundColor(.white.opacity(0.4))
    }
}

/// Gaya tombol Memoir: kursor tangan dan sedikit lebih terang saat di-hover, meredup saat ditekan.
/// Mengecil sedikit saat ditekan; tidak menggeser tata letak di sekitarnya.
struct NotchButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        NotchButtonBody(configuration: configuration)
    }
}

private struct NotchButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        configuration.label
            .brightness(isEnabled && hovered && !configuration.isPressed ? 0.12 : 0)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
            .animation(.spring(response: 0.24, dampingFraction: 0.62), value: configuration.isPressed)
            .hoverCursor(.pointer, active: isEnabled)
    }
}

extension ButtonStyle where Self == NotchButtonStyle {
    static var notch: NotchButtonStyle { NotchButtonStyle() }
}
