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
    private let panelSize = CGSize(width: 760, height: 800)
    private let flash = ScreenFlash()
    private var flashSub: AnyCancellable?

    init(model: RecorderModel) {
        self.model = model
        panel = NotchPanel(contentRect: NSRect(origin: .zero, size: panelSize),
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.ignoresMouseEvents = true
        panel.contentView = FirstMouseHostingView(rootView: NotchView(model: model))

        layout()
        panel.orderFrontRegardless()
        model.notchWindowID = CGWindowID(panel.windowNumber)

        // Penanda momen: tepi seluruh layar menyala hijau sebentar (tidak ikut terekam).
        flashSub = model.$markFlash
            .removeDuplicates()
            .sink { [weak self] mark in
                guard mark != nil else { return }
                Task { @MainActor in self?.flashScreen() }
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

        let idle = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        idle.tolerance = 0.5
        RunLoop.main.add(idle, forMode: .common)
        idleTimer = idle
    }

    private func flashScreen() {
        guard let screen else { return }
        flash.show(on: screen)
    }

    /// Event gerak mouse bisa datang 60-120x per detik; cukup dicek maksimal ±30x per detik.
    private func mouseMoved() {
        let now = Date()
        guard now.timeIntervalSince(lastTick) >= 0.03 else { return }
        lastTick = now
        tick()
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
            if !model.expanded { setExpanded(true) }
        } else if model.expanded,
                  !shouldKeepOpen,
                  Date().timeIntervalSince(lastInside) > 0.4 {
            setExpanded(false)
        }
    }

    private var shouldKeepOpen: Bool {
        if model.isPinned { return true }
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
        setFastTimer(value)
        if value, model.phase == .idle, !model.showingLibrary, !model.showingSettings {
            if model.mode == .tab { model.refreshSources() }
            if model.mode == .voiceMemo { model.refreshMics() }
        }
        withAnimation(Motion.spring) {
            model.expanded = value
        }
    }
}


/// Kilatan border hijau di sekeliling layar saat menandai momen.
/// Jendelanya dibuat hanya saat kilatan muncul lalu dilepas lagi, jadi tidak memakan memori saat idle.
/// Tidak ikut terekam: semua jendela Memoir dikecualikan dari filter perekaman layar.
@MainActor
final class ScreenFlash {
    private var window: NSWindow?
    private var token = 0

    func show(on screen: NSScreen) {
        token += 1
        let current = token
        let window = self.window ?? makeWindow()
        self.window = window
        window.setFrame(screen.frame, display: true)
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            window.animator().alphaValue = 1
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard let self, self.token == current else { return }
            // Versi dengan completionHandler: di dalam Task, versi trailing-closure dianggap async.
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

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.sharingType = .none
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.contentView = NSHostingView(rootView: ScreenFlashView())
        return window
    }
}

private struct ScreenFlashView: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.green, lineWidth: 4)
            .shadow(color: .green.opacity(0.8), radius: 8)
            .ignoresSafeArea()
    }
}
