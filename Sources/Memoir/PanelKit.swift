import AppKit
import SwiftUI

// Kontrol bersama untuk panel notch: kapsul, segmen, dan tombol ikon bulat.

/// Tombol kapsul berlabel. Aktif = putih.
struct PanelPill: View {
    let title: String
    var icon: String?
    var on = false
    var height: CGFloat = 40
    /// Hanya ikon, saat tempatnya sempit.
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon {
                    Image(systemName: icon).font(.system(size: height >= 40 ? 13 : 12, weight: .semibold))
                }
                if !compact {
                    Text(title)
                        .font(.system(size: height >= 40 ? 13 : 12, weight: .semibold))
                        .lineLimit(1)
                        .transition(.opacity)
                }
            }
            .foregroundColor(on ? .black : .white)
            .padding(.horizontal, compact ? 0 : (height >= 40 ? 14 : 12))
            .frame(minWidth: height)
            .frame(height: height)
            .background(Capsule().fill(Color.white.opacity(on ? 0.9 : 0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.notch)
        .fixedSize()
        .animation(.easeOut(duration: 0.15), value: on)
    }
}

/// Tombol ikon bulat. Aktif = putih.
struct RoundIconButton: View {
    let icon: String
    let label: String
    var on = false
    var size: CGFloat = 34
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size >= 40 ? 13 : 12, weight: .semibold))
                .foregroundColor(on ? .black : .white)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.white.opacity(on ? 0.9 : 0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .animation(.easeOut(duration: 0.15), value: on)
        .accessibilityLabel(label)
        .tip(label)
    }
}

/// Pilihan bersegmen di dalam satu kapsul.
struct CapsuleSegment<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    var height: CGFloat = 40
    var title: (Option) -> String
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let on = selection == option
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(on ? 1 : 0.7))
                        .lineLimit(1)
                        .padding(.horizontal, 13)
                        .frame(height: height - 8)
                        .background {
                            if on {
                                Capsule().fill(Color.white.opacity(0.18)).matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.notch)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.white.opacity(0.085)))
        .fixedSize()
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: selection)
    }
}

/// Kartu yang bisa dipilih: putih saat terpilih, abu gelap saat tidak.
struct ChoiceCardBackground: ViewModifier {
    let selected: Bool
    var radius: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .foregroundColor(selected ? .black : .white)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.white.opacity(selected ? 0.92 : 0.085)))
            .animation(.easeOut(duration: 0.15), value: selected)
    }
}

extension View {
    func choiceCard(selected: Bool, radius: CGFloat = 18) -> some View {
        modifier(ChoiceCardBackground(selected: selected, radius: radius))
    }
}

extension Motion {
    /// Pindah halaman di panel: isi baru menajam dari buram, isi lama langsung menghilang.
    static let page = AnyTransition.asymmetric(
        insertion: .modifier(active: PageFocus(amount: 1), identity: PageFocus(amount: 0)),
        removal: .opacity.animation(.easeOut(duration: 0.1)))
}

extension Motion {
    /// Baris kontrol berganti isi di tempat yang sama: yang baru menajam dari arah tombol pemicunya.
    /// `pull` = seberapa jauh baris lama mengerut ke tombol itu saat keluar.
    static func tray(from anchor: UnitPoint, pull: Double = 0.06) -> AnyTransition {
        .asymmetric(insertion: .modifier(active: TrayFocus(amount: 1, anchor: anchor, pull: 0.06),
                                         identity: TrayFocus(amount: 0, anchor: anchor, pull: 0.06)),
                    removal: .modifier(active: TrayFocus(amount: 1, anchor: anchor, pull: pull),
                                       identity: TrayFocus(amount: 0, anchor: anchor, pull: pull))
                        .animation(.easeIn(duration: 0.17)))
    }
}

private struct TrayFocus: ViewModifier {
    let amount: Double
    let anchor: UnitPoint
    let pull: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(1 - amount)
            .blur(radius: reduceMotion ? 0 : 7 * amount)
            .scaleEffect(reduceMotion ? 1 : 1 - pull * amount, anchor: anchor)
    }
}

/// Muncul satu per satu: meluncur keluar dari kiri dengan pegas, sesuai urutannya.
private struct PopIn: ViewModifier {
    let order: Int
    let spin: Double
    let shift: CGFloat?
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let hidden = !shown && !reduceMotion
        let start = shift ?? -34 - CGFloat(order) * 26
        content
            .rotationEffect(.degrees(hidden ? spin : 0))
            .scaleEffect(hidden ? 0.55 : 1, anchor: spin != 0 ? .center : (start > 0 ? .trailing : .leading))
            .offset(x: hidden && spin == 0 ? start : 0)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.66).delay(Double(order) * 0.045)) { shown = true }
            }
    }
}

extension View {
    /// `shift` = titik berangkat bila bukan dari kiri. `spin` = berputar di tempat, tanpa bergeser.
    func popIn(_ order: Int, spin: Double = 0, shift: CGFloat? = nil) -> some View {
        modifier(PopIn(order: order, spin: spin, shift: shift))
    }
}

private struct PageFocus: ViewModifier {
    let amount: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(1 - amount)
            .blur(radius: reduceMotion ? 0 : 9 * amount)
            .scaleEffect(reduceMotion ? 1 : 1 - 0.025 * amount, anchor: .top)
    }
}

/// Kolom cari berbentuk kapsul. Klik di mana saja pada kapsulnya langsung mengetik.
struct SearchField: View {
    let placeholder: String
    @Binding var text: String
    var clearLabel: String
    var height: CGFloat = 34
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: focused ? .semibold : .regular))
                .foregroundColor(.white.opacity(focused ? 1 : 0.6))
                .symbolEffect(.bounce, value: focused)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .tint(.white)
                .focused($focused)
                .onSubmit { focused = false }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(clearLabel)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 13)
        .frame(height: height)
        .inputField(focused: focused, in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { focused = true }
        .hoverCursor(.text)
        .animation(.easeOut(duration: 0.14), value: text.isEmpty)
    }
}

extension View {
    /// Latar kolom ketik: saat fokus lebih terang dengan cincin berwarna seperti pendar notch.
    func inputField<S: InsettableShape>(focused: Bool, in shape: S) -> some View {
        modifier(InputFieldLook(focused: focused, shape: shape))
    }
}

private struct InputFieldLook<S: InsettableShape>: ViewModifier {
    let focused: Bool
    let shape: S

    private static var ring: LinearGradient {
        LinearGradient(colors: [WaveInk.cyan, WaveInk.blue, WaveInk.violet, WaveInk.coral],
                       startPoint: .leading, endPoint: .trailing)
    }

    func body(content: Content) -> some View {
        content
            .background(shape.fill(Color.white.opacity(focused ? 0.15 : 0.085)))
            .overlay(shape.strokeBorder(Self.ring, lineWidth: 1.6).opacity(focused ? 1 : 0).allowsHitTesting(false))
            // Pendar lembut di luar garisnya; mengecil ke garis saat fokus datang.
            .background(shape.stroke(Self.ring, lineWidth: 5).blur(radius: 6)
                .scaleEffect(focused ? 1 : 1.04)
                .opacity(focused ? 0.55 : 0)
                .allowsHitTesting(false))
            // Masuk memantul sedikit; keluar padam halus tanpa pantulan.
            .animation(focused ? .spring(response: 0.32, dampingFraction: 0.75) : .easeOut(duration: 0.26), value: focused)
            .background(BlurWatcher(focused: focused).allowsHitTesting(false).accessibilityHidden(true))
    }
}

/// Melepas fokus kolom ketik saat klik di luarnya, saat Esc, atau saat jendelanya tidak lagi menerima keyboard.
/// macOS sendiri membiarkan kolom tetap fokus bila yang diklik bukan kolom ketik lain.
private struct BlurWatcher: NSViewRepresentable {
    let focused: Bool

    func makeNSView(context: Context) -> WatcherView { WatcherView() }
    func updateNSView(_ view: WatcherView, context: Context) { view.watch(focused) }
    static func dismantleNSView(_ view: WatcherView, coordinator: ()) { view.watch(false) }

    final class WatcherView: NSView {
        private var monitor: Any?
        private var resignObserver: NSObjectProtocol?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func watch(_ on: Bool) {
            guard on != (monitor != nil) else { return }
            guard on else {
                if let monitor { NSEvent.removeMonitor(monitor) }
                if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
                monitor = nil
                resignObserver = nil
                return
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                if event.type == .keyDown {
                    // Esc hanya melepas fokus; panel atau jendelanya tidak ikut tertutup.
                    guard event.keyCode == 53 else { return event }
                    window.makeFirstResponder(nil)
                    return nil
                }
                if !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
                    window.makeFirstResponder(nil)
                }
                return event
            }
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { _ = self?.window?.makeFirstResponder(nil) }
            }
        }
    }
}
