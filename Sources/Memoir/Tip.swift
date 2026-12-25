import AppKit
import SwiftUI

/// Isi tooltip: judul, penjelasan, dan tuts shortcut yang diambil dari akhiran seperti "(⌃⌥D)".
struct TipContent: Equatable {
    let title: String
    let detail: String?
    let keys: [String]

    init(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var keys: [String] = []
        if text.hasSuffix(")"), let open = text.lastIndex(of: "(") {
            let inside = String(text[text.index(after: open)...].dropLast())
            if let first = inside.first, "⌃⌥⇧⌘".contains(first) {
                keys = HotKeys.keycaps(inside)
                text = text[..<open].trimmingCharacters(in: .whitespaces)
            }
        }
        let parts = text.split(separator: "\n", maxSplits: 1).map(String.init)
        title = parts.first ?? ""
        detail = parts.count > 1 ? parts[1] : nil
        self.keys = keys
    }
}

/// Tooltip Memoir. Tooltip bawaan macOS tidak tampil selama aplikasinya tidak aktif, padahal notch
/// memang dipakai tanpa mengaktifkan Memoir; karena itu tooltip-nya jendela kecil sendiri.
@MainActor
final class TipController {
    static let shared = TipController()
    private static let delay: UInt64 = 450_000_000

    private var panel: NSPanel?
    private var hosting: NSHostingView<TipView>?
    private var showTask: Task<Void, Never>?
    private var owner: ObjectIdentifier?
    private var hiddenAt = Date.distantPast
    private var clickMonitor: Any?
    private var visible = false

    /// `anchor` dibaca saat tooltip benar-benar muncul, jadi tetap pas walau panelnya sedang bergerak.
    func schedule(_ text: String, owner: AnyObject, anchor: @escaping @MainActor () -> NSRect?) {
        guard !text.isEmpty else { return }
        self.owner = ObjectIdentifier(owner)
        showTask?.cancel()
        // Pindah dari satu tombol ke tombol sebelahnya: langsung tampil, tidak menunggu lagi.
        let warm = visible || Date().timeIntervalSince(hiddenAt) < 0.35
        showTask = Task { [weak self] in
            if !warm { try? await Task.sleep(nanoseconds: Self.delay) }
            guard !Task.isCancelled, let self, let rect = anchor() else { return }
            self.present(TipContent(text), at: rect)
        }
    }

    func cancel(owner: AnyObject) {
        guard self.owner == ObjectIdentifier(owner) else { return }
        self.owner = nil
        hide()
    }

    private func hide() {
        showTask?.cancel()
        guard visible, let panel else { return }
        visible = false
        hiddenAt = Date()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        } completionHandler: {
            Task { @MainActor in
                if !self.visible { self.panel?.orderOut(nil) }
            }
        }
    }

    private func present(_ content: TipContent, at anchor: NSRect) {
        let panel = panel ?? makePanel()
        self.panel = panel
        hosting?.rootView = TipView(content: content)
        guard let size = hosting?.fittingSize, size.width > 0 else { return }
        let middle = NSPoint(x: anchor.midX, y: anchor.midY)
        guard let area = (NSScreen.screens.first { $0.frame.contains(middle) } ?? NSScreen.main)?.visibleFrame else { return }

        // Elemen besar (mis. kartu rekaman): muncul di dekat kursor, bukan jauh di bawah kartunya.
        var target = anchor
        if anchor.height > 64 {
            let mouse = NSEvent.mouseLocation
            target = NSRect(x: mouse.x, y: mouse.y - 16, width: 1, height: 28)
        }
        let below = target.minY - size.height - 6
        let fits = below >= area.minY
        var origin = NSPoint(x: target.midX - size.width / 2, y: fits ? below : target.maxY + 6)
        origin.x = min(max(origin.x, area.minX + 6), area.maxX - size.width - 6)
        let frame = NSRect(origin: origin, size: size)

        if visible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        } else {
            visible = true
            panel.alphaValue = 0
            panel.setFrame(frame.offsetBy(dx: 0, dy: fits ? 5 : -5), display: true)
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.sharingType = .none
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        // Di atas semua jendela Memoir, termasuk panel notch dan konfirmasi keluar.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 6)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let hosting = NSHostingView(rootView: TipView(content: TipContent("")))
        hosting.sizingOptions = [.intrinsicContentSize]
        panel.contentView = hosting
        self.hosting = hosting
        // Setelah diklik, penjelasannya tidak perlu menghalangi lagi.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.hide()
            return event
        }
        return panel
    }
}

private struct TipView: View {
    let content: TipContent

    /// Teks panjang dibungkus di 250 pt; yang pendek (nil) tetap selebar isinya.
    private var wrapWidth: CGFloat? {
        let title = (content.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)])
        let detail = ((content.detail ?? "") as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)])
        return max(title.width, detail.width) > 250 ? 250 : nil
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(content.title).font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                if let detail = content.detail {
                    Text(detail).font(.system(size: 11)).foregroundColor(.white.opacity(0.7))
                }
            }
            .frame(width: wrapWidth, alignment: .leading)
            .fixedSize(horizontal: wrapWidth == nil, vertical: true)
            if !content.keys.isEmpty {
                HStack(spacing: 3) {
                    ForEach(content.keys, id: \.self) { key in
                        Text(key)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.9))
                            .padding(.horizontal, 5)
                            .frame(minWidth: 19, minHeight: 19)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.16)))
                    }
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(white: 0.16)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
        .fixedSize()
        .environment(\.colorScheme, .dark)
    }
}

extension View {
    /// Tooltip yang juga tampil saat Memoir tidak aktif. Pakai ini, bukan `.help`, di notch dan panel melayang.
    func tip(_ text: String) -> some View { modifier(TipModifier(text: text)) }
}

private struct TipModifier: ViewModifier {
    let text: String
    @State private var anchor = TipAnchor()

    func body(content: Content) -> some View {
        content
            .background(TipAnchorView(anchor: anchor))
            .onHover { inside in
                if inside {
                    TipController.shared.schedule(text, owner: anchor) { anchor.screenRect }
                } else {
                    TipController.shared.cancel(owner: anchor)
                }
            }
            .onDisappear { TipController.shared.cancel(owner: anchor) }
            .accessibilityHint(text)
    }
}

/// Letak elemen di layar.
@MainActor
final class TipAnchor {
    weak var view: NSView?

    nonisolated init() {}

    var screenRect: NSRect? {
        guard let view, let window = view.window, window.isVisible else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

struct TipAnchorView: NSViewRepresentable {
    let anchor: TipAnchor

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }

    private final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
