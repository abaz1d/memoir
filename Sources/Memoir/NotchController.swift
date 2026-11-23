import AppKit
import Combine
import SwiftUI

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // Tanpa ini macOS menggeser panel ke bawah menu bar/notch, sehingga muncul bar hitam di bawah notch.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // Panel menimpa area notch; jangan biarkan SwiftUI menambah safe-area atas (konten jadi turun).
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsetsZero }
}

private final class ZeroSafeAreaHostingView<Content: View>: NSHostingView<Content> {
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsetsZero }
}

/// Panel transparan yang menempel di notch. Saat kursor masuk ke area notch, menu melebar.
@MainActor
final class NotchController {
    private let model: RecorderModel
    private let panel: NotchPanel
    /// Timer cepat (60 ms): hanya saat panel terbuka, untuk menutup bila kursor keluar.
    private var fastTimer: Timer?
    /// Timer cadangan (1 detik) saat tertutup, kalau-kalau event mouse terlewat.
    private var idleTimer: Timer?
    private var mouseMonitors: [Any] = []
    private var lastTick = Date.distantPast
    private var lastInside = Date.distantPast
    private var lastTopBarClickAt = Date.distantPast
    private var lastTopBarClickLoc = NSPoint.zero
    private let panelSize = CGSize(width: 760, height: 800)
    private let flash = ScreenFlash()
    private var topEdgeWindow: ScreenFlashWindow?
    private var topEdgeHideTask: Task<Void, Never>?
    private var flashSub: AnyCancellable?
    private var phaseSub: AnyCancellable?
    private var expandedSub: AnyCancellable?
    private let annotationController: AnnotationController

    init(model: RecorderModel) {
        self.model = model
        self.annotationController = AnnotationController(model: model)
        panel = NotchPanel(contentRect: NSRect(origin: .zero, size: panelSize),
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        // Set isFloatingPanel sebelum level: di AppKit, mengubah isFloatingPanel = true setelah level mereset level ke .floating (3).
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.ignoresMouseEvents = true
        panel.contentView = FirstMouseHostingView(rootView: NotchView(model: model))

        layout()
        panel.orderFrontRegardless()
        model.notchWindowID = CGWindowID(panel.windowNumber)

        // Penanda momen: tepi seluruh layar ikut menyala dengan border gradasi di belakang panel notch (tidak ikut terekam).
        flashSub = model.$markFlash
            .removeDuplicates()
            .sink { [weak self] mark in
                guard mark != nil else { return }
                Task { @MainActor in self?.flashScreen() }
            }

        // Saat menunggu konfirmasi browser atau hitung mundur berjalan, notch tetap terbuka;
        // setelah selesai baru menutup bila kursor tidak di sana.
        phaseSub = model.$phase
            .removeDuplicates()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.model.phase == .waiting || self.model.phase == .countdown {
                        if !self.model.expanded { self.setExpanded(true) }
                    } else {
                        self.tick()
                    }
                }
            }

        expandedSub = model.$expanded
            .removeDuplicates()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.syncTopEdgeAura(active: self.model.expanded)
                }
            }

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.layout() }
        }

        // Saat tertutup: tidak polling 16x per detik lagi. Kursor dipantau lewat event gerak mouse
        // (global = di aplikasi lain, local = di jendela Memoir sendiri).
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            Task { @MainActor in self?.mouseMoved() }
        }) { mouseMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            Task { @MainActor in self?.mouseMoved() }
            return event
        }) { mouseMonitors.append(local) }
        if let click = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in
            let winNum = event.windowNumber
            let count = event.clickCount
            Task { @MainActor in
                guard let self, winNum == self.panel.windowNumber else { return }
                self.handleTopBarClick(clickCount: count)
            }
            return event
        }) { mouseMonitors.append(click) }
        if let globalClick = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in
            let count = event.clickCount
            Task { @MainActor in
                guard let self else { return }
                if self.panel.firstResponder is NSTextView {
                    self.panel.makeFirstResponder(nil)
                }
                self.handleTopBarClick(clickCount: count)
            }
        }) { mouseMonitors.append(globalClick) }

        let idle = Timer(timeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        idle.tolerance = 2.0
        RunLoop.main.add(idle, forMode: .common)
        idleTimer = idle
    }

    private func flashScreen() {
        guard let screen else { return }
        flash.show(on: screen, belowWindowNumber: panel.windowNumber)
    }

    /// Event gerak mouse bisa datang 60-120x per detik; cukup dicek maksimal ±30x per detik.
    private func mouseMoved() {
        let now = Date()
        guard now.timeIntervalSince(lastTick) >= 0.03 else { return }
        lastTick = now
        tick()
    }

    /// Tangkap klik dua kali di baris atas (dari ping hingga speed monitor) saat merekam untuk menandai momen.
    private func handleTopBarClick(clickCount: Int) {
        guard model.expanded,
              model.phase == .recording,
              let screen else { return }
        let topHeight = model.topInset + (model.hasNotch ? 4 : 2)
        let topBarRect = NSRect(
            x: screen.frame.midX - model.expandedSize.width / 2,
            y: screen.frame.maxY - topHeight,
            width: model.expandedSize.width,
            height: topHeight
        )
        let loc = NSEvent.mouseLocation
        guard topBarRect.contains(loc) else { return }
        let now = Date()
        let interval = max(NSEvent.doubleClickInterval, 0.45)
        let withinTime = now.timeIntervalSince(lastTopBarClickAt) <= interval
        let withinDist = hypot(loc.x - lastTopBarClickLoc.x, loc.y - lastTopBarClickLoc.y) <= 16
        if (clickCount >= 2 && clickCount % 2 == 0) || (withinTime && withinDist) {
            lastTopBarClickAt = .distantPast
            model.addMarker()
        } else {
            lastTopBarClickAt = now
            lastTopBarClickLoc = loc
        }
    }

    private func setFastTimer(_ on: Bool) {
        if on, fastTimer == nil {
            let timer = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            fastTimer = timer
        } else if !on {
            fastTimer?.invalidate()
            fastTimer = nil
        }
    }

    /// Layar ber-notch (layar bawaan MacBook) bila ada; kalau tidak, layar utama.
    private var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func layout() {
        guard let screen else { return }
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.hasNotch = true
            model.notchSize = CGSize(width: screen.frame.width - left.width - right.width, height: top)
        } else {
            model.hasNotch = false
        }
        let frame = NSRect(x: screen.frame.midX - panelSize.width / 2,
                           y: screen.frame.maxY - panelSize.height,
                           width: panelSize.width, height: panelSize.height)
        panel.setFrame(frame, display: true)
        layoutTopEdgeWindow(on: screen)
    }

    private func layoutTopEdgeWindow(on screen: NSScreen) {
        guard let window = topEdgeWindow else { return }
        let corner = Self.screenTopCornerRadius(for: screen)
        let stripHeight = max(screen.safeAreaInsets.top, 38) + 40
        let frame = NSRect(x: screen.frame.minX,
                           y: screen.frame.maxY - stripHeight,
                           width: screen.frame.width,
                           height: stripHeight)
        window.setFrame(frame, display: true)
        if let hosting = window.contentView as? ZeroSafeAreaHostingView<TopEdgeAuraView> {
            hosting.rootView = TopEdgeAuraView(model: model, cornerRadius: corner)
        }
    }

    private func syncTopEdgeAura(active: Bool) {
        topEdgeHideTask?.cancel()
        topEdgeHideTask = nil
        if active {
            guard let screen else { return }
            let corner = Self.screenTopCornerRadius(for: screen)
            let window = topEdgeWindow ?? makeTopEdgeWindow(cornerRadius: corner)
            topEdgeWindow = window
            layoutTopEdgeWindow(on: screen)
            window.order(.below, relativeTo: panel.windowNumber)
        } else if let window = topEdgeWindow {
            topEdgeHideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 240_000_000)
                guard !Task.isCancelled, let self, !self.model.expanded else { return }
                window.orderOut(nil)
            }
        }
    }

    private func makeTopEdgeWindow(cornerRadius: CGFloat) -> ScreenFlashWindow {
        let window = ScreenFlashWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.sharingType = .none
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.contentView = ZeroSafeAreaHostingView(rootView: TopEdgeAuraView(model: model, cornerRadius: cornerRadius))
        return window
    }

    static func screenTopCornerRadius(for screen: NSScreen) -> CGFloat {
        screen.safeAreaInsets.top > 0 ? max(12, (screen.safeAreaInsets.top * 0.48).rounded()) : 0
    }

    private func tick() {
        guard let screen else { return }
        var size = model.expanded ? model.expandedSize : model.collapsedSize
        if !model.expanded { size.height = max(size.height, 6) }
        var rect = NSRect(x: screen.frame.midX - size.width / 2,
                          y: screen.frame.maxY - size.height,
                          width: size.width, height: size.height + 4)
        if model.expanded { rect = rect.insetBy(dx: -14, dy: -14) }

        if rect.contains(NSEvent.mouseLocation) {
            lastInside = Date()
            if !model.expanded, NSEvent.pressedMouseButtons == 0 { setExpanded(true) }
        } else if model.expanded,
                  !shouldKeepOpen,
                  Date().timeIntervalSince(lastInside) > 0.4 {
            setExpanded(false)
        }
    }

    private var shouldKeepOpen: Bool {
        if model.isPinned { return true }
        if model.isChoosingFolder { return true }
        if model.phase == .waiting || model.phase == .countdown { return true }
        if NSEvent.pressedMouseButtons != 0 { return true }
        if panel.firstResponder is NSTextView { return true }
        if model.showingLibrary && model.detailPlaying { return true }
        return false
    }

    func toggleExpanded() {
        let next = !model.expanded
        if next { lastInside = Date() } else { model.isPinned = false }
        setExpanded(next)
    }

    private func setExpanded(_ value: Bool) {
        // Saat tertutup, klik diteruskan ke aplikasi di bawahnya.
        panel.ignoresMouseEvents = !value
        if !value, panel.firstResponder is NSTextView {
            panel.makeFirstResponder(nil)
        }
        setFastTimer(value)
        // Cermin ditutup saat notch menutup, supaya kamera tidak menyala lagi tanpa sengaja.
        if !value, model.showingMirror { model.showingMirror = false }
        if value, model.phase == .idle, !model.showingLibrary, !model.showingSettings {
            if model.mode == .tab { model.refreshSources() }
            if model.mode == .voiceMemo { model.refreshMics(syncPreview: false) }
        }
        withAnimation(Motion.spring) {
            model.expanded = value
        }
    }
}

private final class ScreenFlashWindow: NSWindow {
    // Agar jendela kilatan 1 layar penuh tidak digeser ke bawah menu bar/notch oleh macOS.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Kilatan border gradasi 1 layar penuh saat menandai momen (z-index di bawah kontainer notch, tidak ikut terekam).
@MainActor
final class ScreenFlash {
    private var window: ScreenFlashWindow?
    private var token = 0

    func show(on screen: NSScreen, belowWindowNumber notchWindowNumber: Int) {
        token += 1
        let current = token
        let topRadius = NotchController.screenTopCornerRadius(for: screen)
        let bottomRadius: CGFloat = 0
        let content = ScreenFlashView(topRadius: topRadius, bottomRadius: bottomRadius)

        let window = self.window ?? makeWindow(rootView: content)
        if let hosting = window.contentView as? ZeroSafeAreaHostingView<ScreenFlashView> {
            hosting.rootView = content
        }
        self.window = window
        window.setFrame(screen.frame, display: true)
        window.alphaValue = 0
        window.order(.below, relativeTo: notchWindowNumber)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            window.animator().alphaValue = 1
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard let self, self.token == current else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.45
                window.animator().alphaValue = 0
            }, completionHandler: nil)
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard self.token == current else { return }
            window.orderOut(nil)
            self.window = nil
        }
    }

    private func makeWindow(rootView: ScreenFlashView) -> ScreenFlashWindow {
        let window = ScreenFlashWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.sharingType = .none
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.contentView = ZeroSafeAreaHostingView(rootView: rootView)
        return window
    }
}

private struct ScreenFlashView: View {
    let topRadius: CGFloat
    let bottomRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { ctx in
            let now = reduceMotion ? 0 : ctx.date.timeIntervalSinceReferenceDate
            let angle = Angle.radians(NotchAuraBackground.cycleAngle(now, period: 6.5))
            let gradient = AngularGradient(gradient: NotchAuraBackground.outerGradient,
                                           center: UnitPoint(x: 0.5, y: 0.48),
                                           angle: angle)
            let borderShape = UnevenRoundedRectangle(topLeadingRadius: topRadius,
                                                     bottomLeadingRadius: bottomRadius,
                                                     bottomTrailingRadius: bottomRadius,
                                                     topTrailingRadius: topRadius,
                                                     style: .continuous)
            ZStack {
                borderShape
                    .strokeBorder(gradient, lineWidth: 10)
                    .blur(radius: 8)
                    .opacity(0.6)
                borderShape
                    .strokeBorder(gradient, lineWidth: 4)
            }
        }
        .ignoresSafeArea()
    }
}
