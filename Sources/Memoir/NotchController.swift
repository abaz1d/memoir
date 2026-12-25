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

/// Area yang dianggap "kursor masih di panel".
///
/// Saat panel mengecil (pindah ke halaman yang lebih pendek), kursor yang diam bisa mendadak berada di luar.
/// Area lama tetap dihitung sampai kursor masuk ke panel yang baru, atau benar-benar meninggalkan area lama itu.
struct HoverRegion {
    private var last: CGRect?
    private var grace: CGRect?

    mutating func contains(_ point: CGPoint, in rect: CGRect) -> Bool {
        if let last, last != rect, last.contains(point) || grace?.contains(point) == true {
            grace = grace?.union(last) ?? last
        }
        last = rect
        if rect.contains(point) {
            grace = nil
            return true
        }
        if let grace, grace.contains(point) { return true }
        grace = nil
        return false
    }

    mutating func reset() {
        last = nil
        grace = nil
    }
}

/// Bagian jendela notch yang benar-benar terisi: panel, lalu alat gambar dan dock di bawahnya.
/// Jendelanya sendiri kotak transparan yang jauh lebih besar; di luar bagian ini klik harus sampai ke aplikasi lain.
enum NotchHitArea {
    static let dockWidth: CGFloat = 470
    private static let margin: CGFloat = 4

    /// Notch tertutup: apakah kursor cukup dekat sehingga perlu diperiksa teliti.
    /// Hampir semua gerakan mouse terjadi jauh dari sini dan langsung diabaikan.
    static func isNearCollapsed(_ point: CGPoint, top: CGPoint) -> Bool {
        top.y - point.y <= 120 && abs(point.x - top.x) <= 320
    }

    /// `top` = tengah tepi atas layar. `ears` = lengkungan di kiri-kanan atas panel.
    static func contains(_ point: CGPoint, top: CGPoint, panel: CGSize, ears: CGFloat = 20, dock: CGFloat) -> Bool {
        let dx = abs(point.x - top.x)
        let depth = top.y - point.y
        guard depth >= -margin else { return false }
        if depth <= ears { return dx <= panel.width / 2 + ears }
        if depth <= panel.height + margin { return dx <= panel.width / 2 + margin }
        return dock > 0 && depth <= panel.height + dock + margin && dx <= dockWidth / 2
    }
}

/// Panel transparan yang menempel di notch. Saat kursor masuk ke area notch, menu melebar.
@MainActor
final class NotchController {
    private let model: RecorderModel
    private let panel: NotchPanel
    /// Timer cepat (60 ms): hanya saat panel terbuka, untuk menutup bila kursor keluar.
    private var fastTimer: Timer?
    /// Timer cadangan (±10 detik) saat tertutup, kalau-kalau event mouse terlewat.
    private var idleTimer: Timer?
    private var mouseMonitors: [Any] = []
    private var lastTick = Date.distantPast
    private var lastInside = Date.distantPast
    private var lastMarkClickAt = Date.distantPast
    private var lastMarkClickLoc = NSPoint.zero
    private let panelSize = CGSize(width: 860, height: 860)
    private let flash = ScreenFlash()
    /// Dibuka lewat shortcut/menu: tetap terbuka sampai kursor sempat masuk ke panel.
    private var heldOpen = false
    /// Ditutup lewat shortcut/Esc: jangan langsung terbuka lagi selama kursor masih di notch.
    private var suppressHover = false
    /// Kapan kursor mulai singgah di notch tertutup. Terbuka setelah `hoverDelay`, supaya tidak terbuka tak sengaja.
    private var hoverSince: Date?
    private var hoverRegion = HoverRegion()
    private let hoverDelay: TimeInterval = 0.2
    private var messageSub: AnyCancellable?
    private var peekTask: Task<Void, Never>?
    private var handoffTask: Task<Void, Never>?
    private var topEdgeWindow: ScreenFlashWindow?
    private let topEdgeState = TopEdgeAuraState()
    private var topEdgeHideTask: Task<Void, Never>?
    private var flashSub: AnyCancellable?
    private var annotateSub: AnyCancellable?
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
                let marked = mark != nil
                Task { @MainActor in
                    guard let self else { return }
                    if self.topEdgeState.marked != marked { self.topEdgeState.marked = marked }
                    if marked { self.flashScreen() }
                }
            }

        // Saat menunggu konfirmasi browser atau hitung mundur berjalan, notch tetap terbuka;
        // setelah selesai baru menutup bila kursor tidak di sana.
        phaseSub = model.$phase
            .removeDuplicates()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    // Cahaya penanda momen disiapkan di awal, supaya tanda pertama langsung muncul.
                    if self.model.phase == .recording, let screen = self.screen { self.flash.prepare(on: screen) }
                    if self.model.phase == .waiting || self.model.phase == .countdown {
                        if !self.model.expanded { self.setExpanded(true) }
                    } else {
                        self.tick()
                    }
                }
            }

        // Selagi menggambar, kursor ada di atas kanvas Memoir sendiri yang tidak mengirim gerakannya ke pemantau
        // mouse; posisinya diperiksa berkala supaya alat di notch tetap bisa diklik.
        annotateSub = model.$isAnnotating
            .removeDuplicates()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.setFastTimer(self.model.expanded || self.model.isAnnotating)
                    self.tick()
                }
            }

        expandedSub = model.$expanded
            .removeDuplicates()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.syncTopEdgeAura(active: self.model.expanded && self.model.panelGlow)
                    CueCardController.shared.setCovered(self.model.expanded)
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
            // Pemantau event selalu dipanggil di main thread: tanpa membuat Task baru untuk tiap gerakan mouse.
            MainActor.assumeIsolated { self?.mouseMoved() }
        }) { mouseMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.mouseMoved() }
            return event
        }) { mouseMonitors.append(local) }
        if let click = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in
            let winNum = event.windowNumber
            let count = event.clickCount
            Task { @MainActor in
                guard let self, winNum == self.panel.windowNumber else { return }
                if !self.model.expanded {
                    if self.model.openOnClick, !self.model.showsAnnotationTools {
                        self.lastInside = Date()
                        self.setExpanded(true)
                    }
                    return
                }
                self.handleMarkClick(clickCount: count)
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
                self.handleMarkClick(clickCount: count)
            }
        }) { mouseMonitors.append(globalClick) }

        // Esc = tutup, ⌘1–6 = pindah halaman dock (saat panel notch menerima keyboard).
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handleKey(event) ?? false }
            return handled ? nil : event
        }) { mouseMonitors.append(keys) }
        model.onToggleNotch = { [weak self] in self?.toggleExpanded() }
        CueCardController.shared.onShow = { [weak self] size in self?.morphIntoCue(size) ?? false }
        CueCardController.shared.onReturn = { [weak self] size in self?.returnFromCue(size) }

        // Pesan yang datang saat notch tertutup turun sebentar dari notch, lalu masuk lagi.
        messageSub = model.$message.sink { [weak self] text in
            Task { @MainActor in self?.peek(text) }
        }

        let idle = Timer(timeInterval: 10.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        idle.tolerance = 5.0
        RunLoop.main.add(idle, forMode: .common)
        idleTimer = idle
    }

    private func flashScreen() {
        guard let screen else { return }
        flash.show(on: screen, belowWindowNumber: panel.windowNumber)
    }

    /// Event gerak mouse bisa datang 60-120x per detik. Saat notch tertutup, yang jauh dari notch dibuang di sini;
    /// selagi terbuka cukup dicek maksimal ±30x per detik.
    private func mouseMoved() {
        let collapsed = !model.expanded && !model.isAnnotating && !model.showsAnnotationTools
        if collapsed, hoverSince == nil, !suppressHover, panel.ignoresMouseEvents, let screen,
           !NotchHitArea.isNearCollapsed(NSEvent.mouseLocation,
                                         top: CGPoint(x: screen.frame.midX, y: screen.frame.maxY)) { return }
        let now = Date()
        // Di dekat notch tertutup tiap event dihitung, supaya gerakan terakhir saat kursor masuk tidak terlewat.
        guard collapsed || now.timeIntervalSince(lastTick) >= 0.03 else { return }
        lastTick = now
        tick()
    }

    /// Baris kontrol rekaman (48) beserta jaraknya ke tepi bawah panel.
    private static let markExcludedBottom: CGFloat = 72

    /// Klik dua kali di baris atas atau bagian panel yang kosong (kartu waktu, pita suara) saat merekam = tandai momen.
    private func handleMarkClick(clickCount: Int) {
        guard model.expanded,
              model.phase == .recording,
              let screen else { return }
        let size = model.expandedSize
        let topHeight = model.topInset + (model.hasNotch ? 4 : 2)
        let loc = NSEvent.mouseLocation
        let panelRect = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                               width: size.width, height: size.height + 4)
        guard panelRect.contains(loc) else { return }
        if loc.y >= screen.frame.maxY - topHeight {
            // Tombol pin & tutup ada di ujung kanan baris atas; klik di sana bukan penanda momen.
            guard loc.x < panelRect.maxX - NotchTopControls.width - 24 else { return }
        } else {
            // Baris kontrol di bawah tidak ikut: klik beruntun di sana gampang meleset ke sela tombol.
            guard loc.y > panelRect.minY + Self.markExcludedBottom, !HoverCursor.isOverControl(at: loc) else { return }
        }
        let now = Date()
        let interval = max(NSEvent.doubleClickInterval, 0.45)
        let withinTime = now.timeIntervalSince(lastMarkClickAt) <= interval
        let withinDist = hypot(loc.x - lastMarkClickLoc.x, loc.y - lastMarkClickLoc.y) <= 16
        if (clickCount >= 2 && clickCount % 2 == 0) || (withinTime && withinDist) {
            lastMarkClickAt = .distantPast
            model.addMarker()
        } else {
            lastMarkClickAt = now
            lastMarkClickLoc = loc
        }
    }

    private func peek(_ text: String?) {
        guard let text, !text.isEmpty, !model.expanded, !CueCardController.shared.isVisible else { return }
        peekTask?.cancel()
        model.peekMessage = Notice(message: text, files: model.lastFiles).peekText
        peekTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            self?.model.peekMessage = nil
        }
    }

    /// Contekan dibuka dari panel: bentuk panel menyusut persis ke ukuran contekan, lalu bertukar dengannya.
    private func morphIntoCue(_ shape: NotchHandoff) -> Bool {
        guard model.expanded, model.phase != .waiting, model.phase != .countdown else { return false }
        model.isPinned = false
        suppressHover = true
        model.notchHandoff = shape
        setExpanded(false)
        handoffTask?.cancel()
        handoffTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 360_000_000)
            guard !Task.isCancelled else { return }
            // Contekan tampil di belakang dulu, baru panel notch melepas bentuknya.
            CueCardController.shared.reveal()
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard !Task.isCancelled else { return }
            self?.setHandoff(nil)
        }
        return true
    }

    /// Contekan ditutup: panel mengambil alih bentuknya di tempat yang sama, lalu mekar menjadi Beranda
    /// (atau kontrol rekaman bila sedang merekam).
    private func returnFromCue(_ shape: NotchHandoff) {
        guard !model.expanded else { return }
        handoffTask?.cancel()
        setHandoff(shape)
        if model.phase == .idle { model.selectDockTab(.home) }
        handoffTask = Task { [weak self] in
            // Satu-dua frame, supaya mekarnya berangkat dari ukuran contekan.
            try? await Task.sleep(nanoseconds: 34_000_000)
            guard !Task.isCancelled, let self else { return }
            self.lastInside = Date()
            self.suppressHover = false
            self.setExpanded(true)
            self.panel.makeKey()
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard !Task.isCancelled else { return }
            self.setHandoff(nil)
        }
    }

    private func setHandoff(_ shape: NotchHandoff?) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { model.notchHandoff = shape }
    }

    private func endHover() {
        guard hoverSince != nil else { return }
        hoverSince = nil
        model.isNotchHovered = false
        if !model.expanded { setFastTimer(false) }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.window === panel, model.expanded else { return false }
        if event.keyCode == 53 { // Esc
            if panel.firstResponder is NSTextView {
                panel.makeFirstResponder(nil)
                return true
            }
            guard !model.isAnnotating, model.phase != .waiting, model.phase != .countdown else { return false }
            toggleExpanded()
            return true
        }
        guard model.phase == .idle,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .capsLock]) == .command,
              let number = event.charactersIgnoringModifiers.flatMap({ Int($0) }),
              let tab = DockTab(rawValue: number - 1) else { return false }
        withAnimation(Motion.spring) { model.selectDockTab(tab) }
        return true
    }

    private func setIgnoresMouse(_ value: Bool) {
        if panel.ignoresMouseEvents != value { panel.ignoresMouseEvents = value }
    }

    private func setFastTimer(_ wanted: Bool) {
        let on = wanted || model.isAnnotating
        if on, fastTimer == nil {
            let timer = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            timer.tolerance = 0.015
            RunLoop.main.add(timer, forMode: .common)
            fastTimer = timer
        } else if !on {
            fastTimer?.invalidate()
            fastTimer = nil
        }
    }

    /// Layar ber-notch (layar bawaan MacBook) bila ada; kalau tidak, layar utama.
    /// Disimpan karena dibaca di tiap `tick`; dicari ulang hanya saat susunan layar berubah.
    private var screen: NSScreen? {
        if let cachedScreen { return cachedScreen }
        cachedScreen = Self.findScreen()
        return cachedScreen
    }
    private var cachedScreen: NSScreen?

    private static func findScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func layout() {
        cachedScreen = nil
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
            hosting.rootView = TopEdgeAuraView(state: topEdgeState, cornerRadius: corner)
        }
    }

    private func syncTopEdgeAura(active: Bool) {
        topEdgeHideTask?.cancel()
        topEdgeHideTask = nil
        if active {
            guard let screen else { return }
            topEdgeState.active = true
            let corner = Self.screenTopCornerRadius(for: screen)
            let window = topEdgeWindow ?? makeTopEdgeWindow(cornerRadius: corner)
            topEdgeWindow = window
            layoutTopEdgeWindow(on: screen)
            window.order(.below, relativeTo: panel.windowNumber)
        } else if let window = topEdgeWindow {
            topEdgeState.active = false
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
        window.contentView = ZeroSafeAreaHostingView(rootView: TopEdgeAuraView(state: topEdgeState, cornerRadius: cornerRadius))
        return window
    }

    static func screenTopCornerRadius(for screen: NSScreen) -> CGFloat {
        screen.safeAreaInsets.top > 0 ? max(12, (screen.safeAreaInsets.top * 0.48).rounded()) : 0
    }

    private func tick() {
        guard let screen else { return }
        var size = model.expanded ? model.expandedSize : model.collapsedSize
        size.height = model.expanded ? size.height + model.dockExtent : max(size.height, 6)
        var rect = NSRect(x: screen.frame.midX - size.width / 2,
                          y: screen.frame.maxY - size.height,
                          width: size.width, height: size.height + 4)
        if model.expanded { rect = rect.insetBy(dx: -14, dy: -14) }

        let mouse = NSEvent.mouseLocation
        let inside = model.expanded ? hoverRegion.contains(mouse, in: rect) : rect.contains(mouse)
        let pressed = NSEvent.pressedMouseButtons != 0
        if !inside { suppressHover = false }

        if model.expanded {
            // Menyeret rekaman keluar: panel dibuat tembus supaya file bisa dilepas di aplikasi di belakangnya.
            if !pressed { model.isDraggingRecording = false }
            // Di luar bagian yang terlihat, klik diteruskan. Tarikan yang dimulai dari panel tidak diputus di tengah jalan.
            if NotchHitArea.contains(mouse, top: CGPoint(x: screen.frame.midX, y: screen.frame.maxY),
                                     panel: model.expandedSize, dock: model.dockExtent) {
                setIgnoresMouse(false)
            } else if !pressed || model.isDraggingRecording {
                setIgnoresMouse(true)
            }
        } else {
            // Mode klik: panel hanya menerima klik saat kursor tepat di notch.
            // Alat gambar di kiri-kanan notch selalu bisa diklik.
            setIgnoresMouse(!((model.openOnClick || model.showsAnnotationTools) && inside))
        }

        if inside {
            lastInside = Date()
            heldOpen = false
            // Selagi menggambar hanya notch-nya sendiri yang membuka panel; kiri-kanannya berisi tombol.
            let opens = !model.showsAnnotationTools
                || (model.hasNotch && abs(mouse.x - screen.frame.midX) < model.notchSize.width / 2)
            if !opens { endHover() }
            if opens, !model.expanded, !suppressHover, !pressed, model.notchHandoff == nil, !QuitController.shared.isVisible {
                if let since = hoverSince {
                    if !model.openOnClick, Date().timeIntervalSince(since) >= hoverDelay { setExpanded(true) }
                } else {
                    hoverSince = Date()
                    model.isNotchHovered = true
                    setFastTimer(true)
                }
            }
        } else if !model.expanded {
            endHover()
        } else if !shouldKeepOpen,
                  Date().timeIntervalSince(lastInside) > 0.4 {
            setExpanded(false)
        }
    }

    private var shouldKeepOpen: Bool {
        if model.isPinned || heldOpen { return true }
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
        heldOpen = next
        suppressHover = !next
        setExpanded(next)
        // Terima keyboard (Esc, ⌘1–6) tanpa mengaktifkan aplikasi Memoir.
        if next { panel.makeKey() }
    }

    private func setExpanded(_ value: Bool) {
        // Saat tertutup, klik diteruskan ke aplikasi di bawahnya.
        panel.ignoresMouseEvents = !value
        if !value { heldOpen = false }
        hoverSince = nil
        hoverRegion.reset()
        model.isNotchHovered = false
        if value {
            peekTask?.cancel()
            model.peekMessage = nil
        }
        if !value, panel.firstResponder is NSTextView {
            panel.makeFirstResponder(nil)
        }
        setFastTimer(value)
        // Cermin ditutup saat notch menutup, supaya kamera tidak menyala lagi tanpa sengaja.
        if !value, model.showingMirror { model.showingMirror = false }
        // Beranda menyegarkan isinya sendiri saat tampil (lihat HomePanel).
        if value, model.phase == .idle, !model.showingLibrary, !model.showingHome {
            if model.mode == .tab { model.refreshSources() }
            if model.mode == .voiceMemo { model.refreshMics(syncPreview: false) }
        }
        withAnimation(value ? Motion.open : Motion.close) {
            model.expanded = value
        }
        // Langsung disesuaikan dengan letak kursor, tanpa menunggu putaran berikutnya.
        if value { tick() }
    }
}
