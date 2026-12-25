import AppKit
import SwiftUI

/// Wajah notch di konfirmasi keluar. Nilainya bisa dianimasikan supaya raut mukanya berubah mulus.
struct NotchMood: Equatable {
    var open: Double
    var worry: Double
    var joy: Double

    static let calm = NotchMood(open: 1, worry: 0, joy: 0)
    static let worried = NotchMood(open: 1.12, worry: 1, joy: 0)
    static let happy = NotchMood(open: 1, worry: 0, joy: 1)
    static let asleep = NotchMood(open: 0, worry: 0, joy: 0.35)
}

@MainActor
private final class QuitState: ObservableObject {
    enum Stage { case asking, leaving }

    @Published var isOpen = false
    @Published var stage: Stage = .asking
    @Published var line = 0
    var inset: CGFloat = 0
    var notchWidth: CGFloat = 200
}

/// Konfirmasi keluar yang turun dari notch. Dipakai tombol di dock, Pengaturan, dan menu bar.
/// Logout/restart macOS tidak lewat sini, jadi tidak pernah tertahan.
@MainActor
final class QuitController {
    static let shared = QuitController()

    private let state = QuitState()
    private var panel: NSPanel?
    private var monitors: [Any] = []
    private var closeTask: Task<Void, Never>?
    private weak var model: RecorderModel?

    var isVisible: Bool { state.isOpen }

    func ask(_ model: RecorderModel) {
        guard !state.isOpen else { return }
        self.model = model
        if model.expanded { model.onToggleNotch?() }
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else {
            NSApp.terminate(nil)
            return
        }
        closeTask?.cancel()
        state.inset = max(screen.safeAreaInsets.top, 10)
        state.notchWidth = model.hasNotch ? model.notchSize.width : 120
        state.stage = .asking
        state.line = (state.line + 1) % L10n.quitLines.count

        let panel = panel ?? makePanel(model)
        self.panel = panel
        // Pas dengan bentuknya (400 + lengkungan) dan sedikit ruang bayangan.
        let size = CGSize(width: 480, height: state.inset + 256)
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
        installMonitors()
        withAnimation(.spring(response: 0.46, dampingFraction: 0.74)) { state.isOpen = true }
    }

    func cancel() {
        guard state.isOpen, state.stage == .asking else { return }
        removeMonitors()
        withAnimation(Motion.close) { state.isOpen = false }
        closeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard !Task.isCancelled else { return }
            self?.panel?.orderOut(nil)
        }
    }

    fileprivate func confirm() {
        guard state.isOpen, state.stage == .asking else { return }
        removeMonitors()
        withAnimation(.easeInOut(duration: 0.4)) { state.stage = .leaving }
        // Sedang merekam: langsung mulai menyimpan, wajahnya menunggu sampai selesai.
        if let model, model.phase != .idle {
            NSApp.terminate(nil)
            return
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        closeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: reduceMotion ? 250_000_000 : 950_000_000)
            withAnimation(Motion.close) { self?.state.isOpen = false }
            try? await Task.sleep(nanoseconds: 300_000_000)
            NSApp.terminate(nil)
        }
    }

    private func installMonitors() {
        removeMonitors()
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            switch event.keyCode {
            case 53: self.cancel()         // Esc
            case 36, 76: self.confirm()    // Return, Enter
            default: return event
            }
            return nil
        }) { monitors.append(keys) }
        // Klik di aplikasi lain = tidak jadi.
        if let clicks = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            Task { @MainActor in self?.cancel() }
        }) { monitors.append(clicks) }
    }

    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
    }

    private func makePanel(_ model: RecorderModel) -> NSPanel {
        let panel = QuitWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.sharingType = .none
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        // Di atas panel notch (mainMenu + 3): seolah notch-nya sendiri yang turun.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let hosting = FirstMouseHostingView(rootView: QuitView(model: model, state: state))
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }
}

private final class QuitWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private struct QuitView: View {
    private enum Choice { case stay, leave }

    @ObservedObject var model: RecorderModel
    @ObservedObject var state: QuitState
    @State private var hovered: Choice?

    private var mood: NotchMood {
        if state.stage == .leaving { return .asleep }
        switch hovered {
        case .leave: return .worried
        case .stay: return .happy
        case nil: return .calm
        }
    }

    var body: some View {
        let top: CGFloat = state.isOpen ? 20 : 6
        let width: CGFloat = state.isOpen ? 400 : state.notchWidth
        let height: CGFloat = state.inset + (state.isOpen ? (warning == nil ? 206 : 232) : 0)
        ZStack(alignment: .top) {
            NotchShape(topRadius: top, bottomRadius: state.isOpen ? 44 : 9)
                .fill(Color.black)
                .frame(width: width + top * 2, height: height)
                .shadow(color: .black.opacity(state.isOpen ? 0.4 : 0), radius: 16, y: 8)
            if state.isOpen {
                content
                    .padding(.top, state.inset + 8)
                    .frame(width: width)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.86, anchor: .top)),
                        removal: .opacity.animation(.easeOut(duration: 0.1))))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundColor(.white)
        .environment(\.colorScheme, .dark)
        .focusEffectDisabled()
        .onChange(of: state.isOpen) { hovered = nil }
    }

    private var content: some View {
        let line = L10n.quitLines[state.line % L10n.quitLines.count]
        let leaving = state.stage == .leaving
        return VStack(spacing: 0) {
            NotchFaceView(mood: mood, asleep: leaving)
                .frame(width: 150, height: 66)
            Text(leaving ? L10n.quitGoodbye : line.title)
                .font(.system(size: 16, weight: .semibold))
                .contentTransition(.opacity)
                .padding(.top, 6)
            Text(leaving && model.phase != .idle ? L10n.quitSaving : line.detail)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.68))
                .padding(.top, 3)
                .opacity(leaving && model.phase == .idle ? 0 : 1)
            if let warning {
                Text(warning)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.top, 8)
            }
            HStack(spacing: 8) {
                choice(L10n.quitStay, .stay) { QuitController.shared.cancel() }
                choice(L10n.quitLeave, .leave) { QuitController.shared.confirm() }
            }
            .padding(.top, 16)
            .opacity(leaving ? 0 : 1)
            .disabled(leaving)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .padding(.horizontal, 24)
    }

    /// Hal yang benar-benar terdampak disampaikan apa adanya, terpisah dari candaannya.
    private var warning: String? {
        guard state.stage == .asking else { return nil }
        if model.phase != .idle { return L10n.quitRecordingNote }
        if model.transcriptJobs.values.contains(where: { !$0.isFailed }) { return L10n.quitTranscriptNote }
        return nil
    }

    private func choice(_ title: String, _ kind: Choice, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(kind == .stay ? .black : .white)
                .frame(width: 148, height: 40)
                .background(Capsule().fill(Color.white.opacity(kind == .stay ? 0.94 : 0.14)))
                .contentShape(Capsule())
        }
        .buttonStyle(.notch)
        .onHover { inside in
            withAnimation(.spring(response: 0.32, dampingFraction: 0.62)) {
                if inside { hovered = kind } else if hovered == kind { hovered = nil }
            }
        }
    }
}

/// Dua mata yang mengikuti kursor dan berkedip; mendengkur setelah pamit.
struct NotchFaceView: View {
    let mood: NotchMood
    let asleep: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var anchor = TipAnchor()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { ctx in
            let time = ctx.date.timeIntervalSinceReferenceDate
            NotchFace(open: mood.open, worry: mood.worry, joy: mood.joy,
                      gaze: reduceMotion ? .zero : gaze(),
                      blink: reduceMotion || asleep ? 0 : Self.blink(at: time),
                      snore: asleep && !reduceMotion ? time : nil)
        }
        .background(TipAnchorView(anchor: anchor))
        .accessibilityHidden(true)
    }

    /// Arah pandang -1...1, dihitung dari letak kursor terhadap wajahnya di layar.
    @MainActor
    private func gaze() -> CGSize {
        guard let face = anchor.screenRect else { return .zero }
        let center = CGPoint(x: face.midX, y: face.midY)
        let mouse = NSEvent.mouseLocation
        return CGSize(width: min(max((mouse.x - center.x) / 190, -1), 1),
                      height: min(max((center.y - mouse.y) / 130, -1), 1))
    }

    /// Kedipan 0,16 detik, kira-kira tiap 3,4 detik.
    static func blink(at time: Double) -> Double {
        let phase = time.truncatingRemainder(dividingBy: 3.4)
        return phase < 0.16 ? sin(phase / 0.16 * .pi) : 0
    }
}

private struct NotchFace: View, Animatable {
    var open: Double
    var worry: Double
    var joy: Double
    let gaze: CGSize
    let blink: Double
    let snore: Double?

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(open, AnimatablePair(worry, joy)) }
        set {
            open = newValue.first
            worry = newValue.second.first
            joy = newValue.second.second
        }
    }

    var body: some View {
        Canvas { gc, size in
            let mid = CGPoint(x: size.width / 2, y: 30)
            for side in [-1.0, 1.0] { eye(in: gc, x: mid.x + side * 23, y: mid.y, side: side) }

            var mouth = Path()
            let half = CGFloat(7 + 2 * joy)
            let level = CGFloat(57 + 2 * worry)
            let curve = CGFloat(11 * joy - 12 * worry + 2)
            mouth.move(to: CGPoint(x: mid.x - half, y: level))
            mouth.addQuadCurve(to: CGPoint(x: mid.x + half, y: level),
                               control: CGPoint(x: mid.x, y: level + curve))
            gc.stroke(mouth, with: .color(.white), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))

            if let snore {
                for index in 0..<3 {
                    let start = snore / 1.5 + Double(index) / 3
                    let phase = start - start.rounded(.down)
                    let fade = sin(phase * .pi) * 0.9
                    let letter = Text("z")
                        .font(.system(size: 9 + 7 * phase, weight: .bold, design: .rounded))
                        .foregroundColor(.white.opacity(fade))
                    let spot = CGPoint(x: mid.x + CGFloat(44 + 20 * phase), y: CGFloat(26 - 22 * phase))
                    gc.draw(letter, at: spot)
                }
            }
        }
    }

    private func eye(in gc: GraphicsContext, x: CGFloat, y: CGFloat, side: Double) {
        // Senang: mata menyipit lalu berganti lengkungan ^ ^.
        let smile = min(max((joy - 0.5) * 2, 0), 1)
        let lid = max(open * (1 - blink) * (1 - 0.85 * smile), 0)
        let width = CGFloat(22 + 2 * worry)
        let height = CGFloat(max(28 * lid, 3))
        let frame = CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
        var layer = gc
        layer.opacity = 1 - smile
        layer.clip(to: Path(roundedRect: frame, cornerRadius: min(width, height) / 2))
        layer.fill(Path(frame), with: .color(.white))
        if lid > 0.25 {
            let radius = CGFloat(5.6 + 1.6 * worry)
            let pupil = CGPoint(x: x + gaze.width * 5, y: y + gaze.height * 6)
            layer.fill(Path(ellipseIn: CGRect(x: pupil.x - radius, y: pupil.y - radius,
                                              width: radius * 2, height: radius * 2)), with: .color(.black))
            layer.fill(Path(ellipseIn: CGRect(x: pupil.x + 0.6, y: pupil.y - radius * 0.62, width: 3.2, height: 3.2)),
                       with: .color(.white))
        }
        if smile > 0.01 {
            var arc = Path()
            arc.move(to: CGPoint(x: x - 11, y: y + 5))
            arc.addQuadCurve(to: CGPoint(x: x + 11, y: y + 5), control: CGPoint(x: x, y: y - 15))
            gc.stroke(arc, with: .color(.white.opacity(smile)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        if worry > 0.01 {
            var brow = Path()
            brow.move(to: CGPoint(x: x + side * 10, y: y - 20 + 2 * worry))
            brow.addLine(to: CGPoint(x: x - side * 9, y: y - 20 - 5 * worry))
            gc.stroke(brow, with: .color(.white.opacity(worry)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
        }
    }
}
