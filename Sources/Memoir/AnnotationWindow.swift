import AppKit
import Combine
import SwiftUI

private final class AnnotationCanvasPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Mengelola jendela overlay layar penuh transparan untuk corat-coret (dipakai saat idle maupun rekam macOS).
/// Seluruh kontrol alat & warnanya berada langsung sebagai dropdown di dalam card Notch.
@MainActor
final class AnnotationController {
    private let model: RecorderModel
    private var canvasPanel: AnnotationCanvasPanel?
    private var inputView: AnnotationInputNSView?
    private var subs: Set<AnyCancellable> = []
    private var keyMonitor: Any?

    private var currentActive = false
    private var currentTool: AnnotationTool = .pen
    private var currentIsTabMode = false

    init(model: RecorderModel) {
        self.model = model
        let a = model.annotation

        // Penting: @Published memancarkan nilai baru lewat parameter sink (saat willSet properti belum berubah),
        // jadi state selalu diambil dari argumen Combine agar tidak pernah membaca nilai lama.
        Publishers.CombineLatest3(a.$isActive, a.$tool, a.$isTabMode)
            .sink { [weak self] active, tool, isTabMode in
                self?.applyState(active: active, tool: tool, isTabMode: isTabMode)
            }
            .store(in: &subs)

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.applyState(active: self.currentActive, tool: self.currentTool, isTabMode: self.currentIsTabMode)
            }
        }
    }

    private var targetScreen: NSScreen? {
        if let displayID = model.activeAnnotationDisplayID,
           let matched = NSScreen.screens.first(where: { Self.displayID(of: $0) == displayID }) {
            return matched
        }
        return NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    private func applyState(active: Bool, tool: AnnotationTool, isTabMode: Bool) {
        currentActive = active
        currentTool = tool
        currentIsTabMode = isTabMode

        guard active, !isTabMode, let screen = targetScreen else {
            inputView?.setDrawingEnabled(false)
            canvasPanel?.ignoresMouseEvents = true
            if let canvas = canvasPanel, canvas.isKeyWindow { canvas.resignKey() }
            canvasPanel?.orderOut(nil)
            removeKeyMonitor()
            NSCursor.arrow.set()
            return
        }

        let canvas = canvasPanel ?? makeCanvasPanel(on: screen)
        canvasPanel = canvas
        canvas.setFrame(screen.frame, display: true)
        canvas.orderFrontRegardless()

        let captureMouse = tool.isDrawing
        canvas.ignoresMouseEvents = !captureMouse
        inputView?.setDrawingEnabled(captureMouse)
        canvas.invalidateCursorRects(for: inputView ?? canvas.contentView!)

        if captureMouse {
            installKeyMonitor()
            if canvas.frame.contains(NSEvent.mouseLocation) {
                NSCursor.crosshair.set()
            }
        } else {
            if canvas.isKeyWindow { canvas.resignKey() }
            removeKeyMonitor()
            NSCursor.arrow.set()
        }
    }

    private func makeCanvasPanel(on screen: NSScreen) -> AnnotationCanvasPanel {
        let panel = AnnotationCanvasPanel(contentRect: screen.frame,
                                          styleMask: [.borderless, .nonactivatingPanel],
                                          backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.sharingType = .none
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true

        let container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        container.autoresizingMask = [.width, .height]

        let strokesHosting = FirstMouseHostingView(rootView: AnnotationStrokesView(annotation: model.annotation) { [weak self] in
            guard let s = self?.targetScreen else { return .zero }
            return CGDisplayBounds(Self.displayID(of: s)).origin
        })
        strokesHosting.frame = container.bounds
        strokesHosting.autoresizingMask = [.width, .height]
        container.addSubview(strokesHosting)

        let input = AnnotationInputNSView(frame: container.bounds)
        input.autoresizingMask = [.width, .height]
        input.originProvider = { [weak self] in
            guard let s = self?.targetScreen else { return .zero }
            return CGDisplayBounds(Self.displayID(of: s)).origin
        }
        input.onDown = { [weak self] pt in self?.model.annotation.beginStroke(at: pt) }
        input.onDrag = { [weak self] pt in self?.model.annotation.updateStroke(to: pt) }
        input.onUp = { [weak self] in self?.model.annotation.endStroke() }
        container.addSubview(input)
        self.inputView = input

        panel.contentView = container
        return panel
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            guard self.currentActive, !self.currentIsTabMode else { return event }
            if event.keyCode == 53, self.currentTool.isDrawing { // Escape
                Task { @MainActor in self.model.annotation.selectPointer() }
                return nil
            }
            if event.modifierFlags.contains(.command),
               event.charactersIgnoringModifiers?.lowercased() == "z" {
                Task { @MainActor in self.model.annotation.undo() }
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

// MARK: - Lapisan Render Goresan (SwiftUI Canvas)

private struct AnnotationStrokesView: View {
    @ObservedObject var annotation: AnnotationModel
    let screenOrigin: () -> CGPoint

    var body: some View {
        Canvas { ctx, _ in
            let origin = screenOrigin()
            for stroke in annotation.strokes {
                draw(stroke, origin: origin, in: &ctx)
            }
            if let draft = annotation.draft {
                draw(draft, origin: origin, in: &ctx)
            }
        }
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func draw(_ stroke: AnnotationStroke, origin: CGPoint, in ctx: inout GraphicsContext) {
        let built = AnnotationRenderer.swiftUIPath(for: stroke, origin: origin)
        guard !built.path.isEmpty else { return }
        let color = stroke.color.swiftUIColor
        if built.isDot {
            ctx.fill(built.path, with: .color(color))
        } else {
            ctx.stroke(built.path, with: .color(color),
                       style: StrokeStyle(lineWidth: stroke.lineWidth, lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: - Lapisan Input Mouse & Kursor AppKit

/// Menangkap mouseDown/Dragged/Up dengan akurat di jendela overlay transparan (isFlipped agar cocok koordinat Quartz).
private final class AnnotationInputNSView: NSView {
    var originProvider: (() -> CGPoint)?
    var onDown: ((CGPoint) -> Void)?
    var onDrag: ((CGPoint) -> Void)?
    var onUp: (() -> Void)?

    private var drawingEnabled = false
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setDrawingEnabled(_ enabled: Bool) {
        guard drawingEnabled != enabled else { return }
        drawingEnabled = enabled
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard drawingEnabled else { return }
        // Opacity sangat tipis agar WindowServer menangkap klik di seluruh layar tanpa terlihat secara visual.
        NSColor(white: 0, alpha: 0.002).setFill()
        dirtyRect.fill()
    }

    override func resetCursorRects() {
        discardCursorRects()
        if drawingEnabled {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func cursorUpdate(with event: NSEvent) {
        if drawingEnabled {
            NSCursor.crosshair.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        if !drawingEnabled { NSCursor.arrow.set() }
    }

    override func mouseDown(with event: NSEvent) {
        guard drawingEnabled else { return }
        onDown?(quartzPoint(from: event))
    }

    override func mouseDragged(with event: NSEvent) {
        guard drawingEnabled else { return }
        onDrag?(quartzPoint(from: event))
    }

    override func mouseUp(with event: NSEvent) {
        guard drawingEnabled else { return }
        onUp?()
    }

    private func quartzPoint(from event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        let origin = originProvider?() ?? .zero
        return CGPoint(x: origin.x + local.x, y: origin.y + local.y)
    }
}
