import AppKit
import SwiftUI

/// Animasi gelombang: bergerak cepat dan tinggi saat merekam, rata dan pelan saat diam.
/// Gelombang yang tingginya mengikuti level suara yang benar-benar masuk ke rekaman.
/// Diam / mute = garis hampir rata; ada suara = gelombang naik.
struct WaveView: View {
    var meter: AudioLevel
    var active: Bool
    var color: Color = .red

    /// Keadaan gerak antar-frame. Fase dijumlahkan per frame (bukan waktu × kecepatan) supaya
    /// gelombang tidak melompat saat kecepatannya berubah; level dihaluskan per frame.
    private final class WaveMotion {
        var phase: Double = 0
        var level: Double = 0
        var last: Date?
    }

    @State private var motion = WaveMotion()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // 60 fps hanya saat aktif; saat jeda cukup pelan agar level turun mulus tanpa boros GPU.
        TimelineView(.animation(minimumInterval: active ? 1.0 / 60.0 : 1.0 / 10.0, paused: reduceMotion)) { ctx in
            Canvas { gc, size in
                let m = motion
                let dt = min(max(ctx.date.timeIntervalSince(m.last ?? ctx.date), 0), 0.1)
                m.last = ctx.date

                // Level target dihaluskan: naik agak cepat, turun pelan.
                let target = active ? Double(meter.value) : 0
                let rate = target > m.level ? 14.0 : 5.0
                m.level += (target - m.level) * min(1, dt * rate)
                // Kecepatan ikut level, fase dijumlahkan supaya geraknya mulus.
                m.phase += dt * (2.2 + 7 * m.level)

                let level = CGFloat(m.level)
                let amp = size.height * (0.05 + 0.43 * level)
                let width = max(size.width, 1)
                for i in 0..<3 {
                    var p = Path()
                    let phase = m.phase + Double(i) * 0.9
                    let freq = 0.14 + Double(i) * 0.05
                    let scale: CGFloat = 1 - CGFloat(i) * 0.25
                    // Titik tiap 2 pt (titik terakhir tepat di ujung kanan).
                    let steps = max(Int((width / 2).rounded(.up)), 1)
                    for step in 0...steps {
                        let x = min(CGFloat(step) * 2, width)
                        // Ujung kiri-kanan meruncing supaya terlihat seperti gelombang suara.
                        let edge = sin(Double.pi * Double(x) / Double(width))
                        let y = size.height / 2 + CGFloat(sin(Double(x) * freq + phase) * edge) * amp * scale
                        if step == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    let opacity = (0.4 + 0.55 * Double(min(level * 4, 1))) - Double(i) * 0.25
                    gc.stroke(p, with: .color(color.opacity(opacity)),
                              style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}

/// Teks satu baris yang berjalan (marquee) bila terlalu panjang, bukan dipotong "…".
struct MarqueeText: View {
    let text: String
    var font: Font = .system(size: 10)
    var color: Color = .white.opacity(0.6)
    /// Kecepatan geser (point per detik).
    var speed: CGFloat = 32

    private let gap: CGFloat = 40
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var running = false

    private var overflows: Bool { textWidth > boxWidth + 1 }

    var body: some View {
        // Dasar selebar ruang yang tersedia (lebar idealnya kecil). Teks yang bergerak ada di overlay,
        // jadi seberapa pun panjang teksnya, ia tidak pernah melebarkan panel.
        Text("Ag").font(font).lineLimit(1).hidden()
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                HStack(spacing: gap) {
                    Text(text).font(font).fixedSize()
                    if overflows { Text(text).font(font).fixedSize() }
                }
                .foregroundColor(color)
                .offset(x: overflows && running ? -(textWidth + gap) : 0)
                .animation(overflows && running
                           ? .linear(duration: Double((textWidth + gap) / speed)).delay(1.2).repeatForever(autoreverses: false)
                           : .linear(duration: 0),
                           value: running)
            }
            .clipped()
            .mask(
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: overflows ? 8 : 0)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: overflows ? 12 : 0)
                }
            )
        .background(GeometryReader { geo in
            Color.clear.preference(key: MarqueeBoxWidth.self, value: geo.size.width)
        })
        .background(
            Text(text).font(font).fixedSize().hidden()
                .background(GeometryReader { geo in
                    Color.clear.preference(key: MarqueeTextWidth.self, value: geo.size.width)
                })
        )
        .onPreferenceChange(MarqueeBoxWidth.self) { boxWidth = $0 }
        .onPreferenceChange(MarqueeTextWidth.self) { textWidth = $0 }
        .onAppear { restart() }
        .onChange(of: text) { restart() }
    }

    private func restart() {
        running = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { running = true }
    }
}

private struct MarqueeBoxWidth: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct MarqueeTextWidth: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Tombol aksi utama di notch dengan sudut membulat 10 pt dan padding seragam.
struct NotchActionButton<Label: View>: View {
    var fill: Color
    var compact = false
    var action: () -> Void
    @ViewBuilder var label: () -> Label

    var body: some View {
        Button(action: action) {
            label()
                .frame(maxWidth: compact ? nil : .infinity)
                .padding(.vertical, 9)
                .padding(.horizontal, compact ? 14 : 0)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
                .sheen(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
    }
}

/// Pemilih opsi berbentuk pill segmen seragam (dipakai di filter Library & resolusi video).
struct SegmentedPill<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    var horizontalPadding: CGFloat = 8
    var title: (Option) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let on = selection == option
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(on ? .white : .white.opacity(0.5))
                        .padding(.horizontal, horizontalPadding).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(on ? Color.white.opacity(0.18) : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.notch)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .surface(8, fill: 0.06)
    }
}

/// Ikon status transkrip di kartu rekaman: belum ada, antre, menyiapkan, berjalan (cincin), gagal, selesai.
struct TranscriptBadge: View {
    let job: TranscriptJob?
    let done: Bool

    var body: some View {
        ZStack {
            if let job {
                switch job {
                case .queued:
                    Image(systemName: "clock").foregroundColor(.white.opacity(0.6))
                case .downloading(let progress):
                    ring(max(progress, 0.08))
                case .preparing:
                    ring(0.08)
                case .running(let progress):
                    ring(max(progress, 0.08))
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                }
            } else {
                Image(systemName: done ? "text.bubble.fill" : "text.bubble")
                    .foregroundColor(done ? .green : .white.opacity(0.7))
            }
        }
        .font(.system(size: 11))
        .frame(width: 14, height: 14)
        .animation(.easeOut(duration: 0.2), value: job)
    }

    private func ring(_ progress: Double) -> some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.18), lineWidth: 2)
            Circle().trim(from: 0, to: CGFloat(min(progress, 1)))
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 12, height: 12)
    }
}

/// Ikon bendera penanda momen bergaya Material Symbols (`flag-2`, viewBox 24×24).
struct FlagMarkerIcon: View {
    var size: CGFloat = 14

    var body: some View {
        FlagMarkerShape()
            .frame(width: size, height: size)
    }
}

private struct FlagMarkerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 24
        let sy = rect.height / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }
        var path = Path()
        // SVG path material-symbols:flag-2: M5 22V3h16l-2 5l2 5H7v9z
        path.move(to: p(5, 22))
        path.addLine(to: p(5, 3))
        path.addLine(to: p(21, 3))
        path.addLine(to: p(19, 8))
        path.addLine(to: p(21, 13))
        path.addLine(to: p(7, 13))
        path.addLine(to: p(7, 22))
        path.closeSubpath()
        return path
    }
}

/// Ikon sapu untuk menghapus semua coretan layar.
struct BroomIcon: View {
    var size: CGFloat = 13

    var body: some View {
        BroomShape()
            .frame(width: size, height: size)
    }
}

private struct BroomShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 24
        let sy = rect.height / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }
        var path = Path()
        path.move(to: p(15, 3))
        path.addLine(to: p(17.5, 4.5))
        path.addLine(to: p(12.5, 12.5))
        path.addLine(to: p(10, 11))
        path.closeSubpath()

        path.move(to: p(7, 11))
        path.addLine(to: p(15.5, 14.5))
        path.addLine(to: p(13.5, 21))
        path.addLine(to: p(11, 20.5))
        path.addLine(to: p(11.5, 17.5))
        path.addLine(to: p(9.5, 20.2))
        path.addLine(to: p(7.2, 19.6))
        path.addLine(to: p(8.2, 16.5))
        path.addLine(to: p(6.2, 19))
        path.addLine(to: p(4, 17.8))
        path.closeSubpath()
        return path
    }
}

// MARK: - Scrollbar macOS rounded (selalu tampil saat bisa di-scroll)

/// ScrollView vertikal dengan jalur & thumb scrollbar rounded bergaya macOS yang menempel di sisi kanan.
struct RoundedScrollView<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @StateObject private var bridge = ScrollViewBridge()

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(ScrollViewFinder(bridge: bridge).allowsHitTesting(false))
            }
            .scrollIndicators(.never)

            RoundedScrollbarOverlay(bridge: bridge)
        }
    }
}

private struct RoundedScrollbarOverlay: View {
    @ObservedObject var bridge: ScrollViewBridge
    @State private var hovered = false
    @State private var dragGrabOffset: CGFloat?

    var body: some View {
        if bridge.scrollable {
            let dragging = dragGrabOffset != nil
            let trackWidth: CGFloat = (hovered || dragging) ? 8 : 7
            let inset: CGFloat = 1
            let thumbWidth = trackWidth - inset * 2

            GeometryReader { geo in
                let availH = max(geo.size.height - inset * 2, 1)
                let thumbH = min(max(availH * bridge.thumbRatio, 24), availH)
                let travel = max(availH - thumbH, 0)
                let thumbY = inset + bridge.progress * travel

                ZStack(alignment: .top) {
                    Capsule()
                        .fill(Color.white.opacity(hovered || dragging ? 0.14 : 0.09))
                        .frame(width: trackWidth)
                    Capsule()
                        .fill(Color.white.opacity(dragging ? 0.65 : (hovered ? 0.50 : 0.36)))
                        .frame(width: thumbWidth, height: thumbH)
                        .offset(y: thumbY)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            if dragGrabOffset == nil {
                                let inThumb = value.startLocation.y >= thumbY && value.startLocation.y <= thumbY + thumbH
                                dragGrabOffset = inThumb ? (value.startLocation.y - thumbY) : (thumbH / 2)
                            }
                            let targetTop = min(max(value.location.y - inset - (dragGrabOffset ?? 0), 0), travel)
                            let nextProgress = travel > 0 ? targetTop / travel : 0
                            bridge.scroll(toProgress: nextProgress)
                        }
                        .onEnded { _ in
                            dragGrabOffset = nil
                        }
                )
            }
            .frame(width: 8)
            .frame(maxHeight: .infinity)
            .padding(.trailing, 3)
            .padding(.vertical, 4)
        }
    }
}

@MainActor
private final class ScrollViewBridge: ObservableObject {
    weak var scrollView: NSScrollView?
    @Published var viewportHeight: CGFloat = 0
    @Published var contentHeight: CGFloat = 0
    @Published var progress: CGFloat = 0

    var maxScroll: CGFloat { max(contentHeight - viewportHeight, 0) }
    var scrollable: Bool { viewportHeight > 1 && maxScroll > 1 }
    var thumbRatio: CGFloat {
        guard scrollable else { return 1 }
        return min(max(viewportHeight / max(contentHeight, 1), 0), 1)
    }

    func sync() {
        guard let scrollView, let doc = scrollView.documentView else { return }
        let vis = scrollView.documentVisibleRect
        let docBounds = doc.bounds
        let vh = vis.height
        let ch = docBounds.height
        let ms = max(ch - vh, 0)
        let p: CGFloat
        if ms > 1 {
            let offset = doc.isFlipped ? (vis.minY - docBounds.minY) : (docBounds.maxY - vis.maxY)
            p = min(max(offset / ms, 0), 1)
        } else {
            p = 0
        }
        if abs(viewportHeight - vh) > 0.5 { viewportHeight = vh }
        if abs(contentHeight - ch) > 0.5 { contentHeight = ch }
        if abs(progress - p) > 0.0005 { progress = p }
    }

    func scroll(toProgress t: CGFloat) {
        guard let scrollView, let doc = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let vis = scrollView.documentVisibleRect
        let docBounds = doc.bounds
        let maxScroll = max(docBounds.height - vis.height, 0)
        guard maxScroll > 0 else { return }

        let clamped = min(max(t, 0), 1)
        let newY = doc.isFlipped
            ? docBounds.minY + clamped * maxScroll
            : docBounds.maxY - vis.height - clamped * maxScroll
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: newY))
        scrollView.reflectScrolledClipView(clip)
        sync()
    }
}

private struct ScrollViewFinder: NSViewRepresentable {
    let bridge: ScrollViewBridge
    func makeNSView(context: Context) -> ScrollProbeView { ScrollProbeView(bridge: bridge) }
    func updateNSView(_ view: ScrollProbeView, context: Context) { view.attachIfNeeded() }
}

private final class ScrollProbeView: NSView {
    let bridge: ScrollViewBridge
    private weak var observedClip: NSClipView?
    private weak var observedDoc: NSView?
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

    init(bridge: ScrollViewBridge) {
        self.bridge = bridge
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        for obs in observers { NotificationCenter.default.removeObserver(obs) }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        attachIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        attachIfNeeded()
    }

    override func layout() {
        super.layout()
        attachIfNeeded()
    }

    func attachIfNeeded() {
        guard let scrollView = enclosingScrollView else { return }
        if scrollView.hasVerticalScroller { scrollView.hasVerticalScroller = false }
        let clip = scrollView.contentView
        let doc = scrollView.documentView
        if bridge.scrollView !== scrollView || observedClip !== clip || observedDoc !== doc {
            bridge.scrollView = scrollView
            for obs in observers { NotificationCenter.default.removeObserver(obs) }
            observers.removeAll()
            observedClip = clip
            observedDoc = doc

            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            observe(NSView.boundsDidChangeNotification, object: clip)
            observe(NSView.frameDidChangeNotification, object: clip)
            if let doc {
                doc.postsFrameChangedNotifications = true
                observe(NSView.frameDidChangeNotification, object: doc)
            }
        }
        DispatchQueue.main.async { [weak bridge] in
            bridge?.sync()
        }
    }

    private func observe(_ name: Notification.Name, object: AnyObject) {
        let obs = NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak bridge] _ in
            Task { @MainActor in bridge?.sync() }
        }
        observers.append(obs)
    }
}

extension View {
    /// Mengubah kursor menjadi pointing hand saat melayang di atas area interaktif, termasuk pada panel non-key.
    func pointingHandCursor(_ active: Bool = true) -> some View {
        overlay(PointingCursorOverlay(active: active))
    }
}

private struct PointingCursorOverlay: NSViewRepresentable {
    let active: Bool
    func makeNSView(context: Context) -> PointingCursorView { PointingCursorView(active: active) }
    func updateNSView(_ view: PointingCursorView, context: Context) { view.setActive(active) }
}

private final class PointingCursorView: NSView {
    private var isActive: Bool
    private var isInside = false
    private var area: NSTrackingArea?

    init(active: Bool) {
        self.isActive = active
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if isInside { NSCursor.arrow.set() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        if isInside {
            (active ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, isInside {
            isInside = false
            NSCursor.arrow.set()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(next)
        area = next
    }

    override func mouseEntered(with event: NSEvent) {
        isInside = true
        if isActive { NSCursor.pointingHand.set() }
    }

    override func cursorUpdate(with event: NSEvent) {
        if isActive {
            NSCursor.pointingHand.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    override func mouseExited(with event: NSEvent) {
        isInside = false
        NSCursor.arrow.set()
    }
}
