import AppKit
import SwiftUI

// Bentuk kursor di panel notch, contekan, dan jendela Memoir.

/// Kursor yang tampil di atas sebuah elemen.
enum HoverCursor {
    /// Tangan menunjuk: bisa diklik.
    case pointer
    /// Garis teks: bisa diketik.
    case text
    /// Panah dua arah: bisa digeser mendatar / tegak.
    case slideX, slideY

    var nsCursor: NSCursor {
        switch self {
        case .pointer: return .pointingHand
        case .text: return .iBeam
        case .slideX: return .resizeLeftRight
        case .slideY: return .resizeUpDown
        }
    }
}

extension HoverCursor {
    /// Apakah titik layar ini berada di atas tombol, slider, atau elemen lain yang bisa dipakai.
    @MainActor
    static func isOverControl(at point: NSPoint) -> Bool { HoverCursorCenter.shared.covers(point) }
}

extension View {
    /// Ganti bentuk kursor saat berada di atas elemen ini, juga ketika Memoir bukan aplikasi yang sedang aktif.
    func hoverCursor(_ cursor: HoverCursor, active: Bool = true) -> some View {
        modifier(HoverCursorModifier(cursor: cursor, active: active))
    }

    /// Matikan efek kursor untuk satu bagian (mis. halaman yang sedang digeser keluar dari panel).
    func hoverCursorsEnabled(_ enabled: Bool) -> some View {
        environment(\.hoverCursorsEnabled, enabled)
    }
}

private struct HoverCursorsEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

private extension EnvironmentValues {
    var hoverCursorsEnabled: Bool {
        get { self[HoverCursorsEnabledKey.self] }
        set { self[HoverCursorsEnabledKey.self] = newValue }
    }
}

private struct HoverCursorModifier: ViewModifier {
    let cursor: HoverCursor
    let active: Bool
    @Environment(\.hoverCursorsEnabled) private var enabled

    func body(content: Content) -> some View {
        content.background(HoverCursorArea(cursor: active && enabled ? cursor : nil).accessibilityHidden(true))
    }
}

private struct HoverCursorArea: NSViewRepresentable {
    let cursor: HoverCursor?

    func makeNSView(context: Context) -> HoverCursorView {
        let view = HoverCursorView()
        view.cursor = cursor
        return view
    }

    func updateNSView(_ view: HoverCursorView, context: Context) { view.cursor = cursor }
}

private final class HoverCursorView: NSView {
    var cursor: HoverCursor? {
        didSet { if cursor != oldValue, isInside { HoverCursorCenter.shared.refresh() } }
    }
    private var isInside = false
    private var area: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(next)
        area = next
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { setInside(false) }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseEntered(with event: NSEvent) { setInside(true) }
    override func mouseExited(with event: NSEvent) { setInside(false) }
    // SwiftUI dan macOS kadang mengembalikan kursor ke panah di tengah jalan; pasang lagi bila berubah.
    override func mouseMoved(with event: NSEvent) { HoverCursorCenter.shared.refresh() }
    override func cursorUpdate(with event: NSEvent) { HoverCursorCenter.shared.refresh() }

    private func setInside(_ inside: Bool) {
        guard isInside != inside else { return }
        isInside = inside
        if inside {
            HoverCursorCenter.shared.enter(self)
        } else {
            HoverCursorCenter.shared.exit(self)
        }
    }
}

/// Satu penentu kursor untuk semua elemen. Tanpa ini, pindah antar tombol berdempetan atau tombol di dalam kartu
/// membuat kursor berkedip ke panah, karena urutan "masuk" dan "keluar" tidak pasti.
@MainActor
private final class HoverCursorCenter {
    static let shared = HoverCursorCenter()

    private struct Entry { weak var view: HoverCursorView? }
    private var entries: [Entry] = []

    func enter(_ view: HoverCursorView) {
        entries.removeAll { $0.view == nil || $0.view === view }
        entries.append(Entry(view: view))
        refresh()
    }

    func exit(_ view: HoverCursorView) {
        entries.removeAll { $0.view == nil || $0.view === view }
        if current == nil { NSCursor.arrow.set() } else { refresh() }
    }

    /// Elemen terkecil yang menang: tombol di dalam kartu mengalahkan kartunya.
    private var current: NSCursor? {
        entries.compactMap(\.view)
            .filter { $0.cursor != nil }
            .min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }?
            .cursor?.nsCursor
    }

    /// Letaknya dicek ulang, bukan sekadar "pernah masuk", karena panel bisa berubah ukuran di bawah kursor yang diam.
    func covers(_ point: NSPoint) -> Bool {
        entries.compactMap(\.view).contains { view in
            guard view.cursor != nil, let window = view.window else { return false }
            return window.convertToScreen(view.convert(view.bounds, to: nil)).contains(point)
        }
    }

    func refresh() {
        // Selalu dipasang ulang: selagi Memoir tidak aktif, `NSCursor.current` belum tentu yang tampil di layar.
        current?.set()
    }
}

enum BackgroundCursor {
    /// macOS mengabaikan perubahan kursor dari aplikasi yang tidak aktif, padahal panel notch sengaja tidak
    /// mengaktifkan Memoir. Properti ini membukanya. Bukan API publik, jadi dicari saat berjalan:
    /// bila suatu saat hilang, kursornya saja yang kembali jadi panah.
    static func enable() {
        typealias MainConnection = @convention(c) () -> Int32
        typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let connection = dlsym(everywhere, "CGSMainConnectionID"),
              let property = dlsym(everywhere, "CGSSetConnectionProperty") else { return }
        let id = unsafeBitCast(connection, to: MainConnection.self)()
        _ = unsafeBitCast(property, to: SetProperty.self)(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}
