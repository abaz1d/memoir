import SwiftUI

/// Token tampilan Memoir: satu sumber untuk garis tepi, permukaan, kilau tombol, dan umpan balik tombol.
enum Theme {
    /// Garis tepi tipis pada permukaan, kartu, dan tombol bulat.
    static let hairline = Color.white.opacity(0.08)
    static let hairlineWidth: CGFloat = 0.5
    /// Kilau halus di bagian atas tombol berwarna supaya tidak terlihat datar.
    static let sheen = LinearGradient(colors: [Color.white.opacity(0.13), Color.white.opacity(0)],
                                      startPoint: .top, endPoint: .center)
}

extension View {
    /// Permukaan panel: isi putih transparan + garis tepi tipis, sudut melengkung halus.
    func surface(_ radius: CGFloat = 9, fill: Double = 0.05) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(fill)))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: Theme.hairlineWidth)
                .allowsHitTesting(false))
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

/// Gaya tombol Memoir: sedikit lebih terang saat di-hover, meredup saat ditekan.
/// Tidak mengubah ukuran, warna dasar, atau tata letak tombol.
struct NotchButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        NotchButtonBody(configuration: configuration)
    }
}

private struct NotchButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    var body: some View {
        configuration.label
            .brightness(isEnabled && hovered && !configuration.isPressed ? 0.06 : 0)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == NotchButtonStyle {
    static var notch: NotchButtonStyle { NotchButtonStyle() }
}
