import AppKit
import ScreenCaptureKit
import SwiftUI

// Panduan "klik ikon ini" saat menunggu izin rekam tab: jendela browser diredupkan, ikon Memoir disorot.
//
// Ekstensi tidak bisa menggambar di toolbar browser, dan Chrome tidak memberi tahu letak ikonnya.
// Jadi ekstensi mengganti ikonnya menjadi suar merah muda, lalu Memoir mencari suar itu di gambar jendela browser.

/// Pencari suar di gambar toolbar. Warnanya sama dengan `beaconIcon` di ChromeExtension/background.js.
enum Beacon {
    /// `pixels` = RGBA 8-bit, baris teratas dulu. Hasilnya dalam piksel gambar itu.
    static func find(in pixels: [UInt8], width: Int, height: Int, scale: CGFloat) -> CGRect? {
        guard width > 0, height > 0, pixels.count >= width * height * 4 else { return nil }
        func isPink(_ index: Int) -> Bool {
            let r = Int(pixels[index * 4]), g = Int(pixels[index * 4 + 1]), b = Int(pixels[index * 4 + 2])
            return r > 205 && g < 115 && b > 80 && b < 175 && r - g > 120
        }
        func isWhite(_ x: Int, _ y: Int) -> Bool {
            let index = (y * width + x) * 4
            return pixels[index] > 215 && pixels[index + 1] > 200 && pixels[index + 2] > 200
        }
        var visited = [Bool](repeating: false, count: width * height)
        var best: CGRect?
        for start in 0..<(width * height) where !visited[start] && isPink(start) {
            var stack = [start]
            visited[start] = true
            var minX = width, maxX = 0, minY = height, maxY = 0, count = 0
            func visit(_ next: Int) {
                guard !visited[next], isPink(next) else { return }
                visited[next] = true
                stack.append(next)
            }
            while let index = stack.popLast() {
                let x = index % width, y = index / width
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                count += 1
                if x > 0 { visit(index - 1) }
                if x < width - 1 { visit(index + 1) }
                if y > 0 { visit(index - width) }
                if y < height - 1 { visit(index + width) }
            }
            // Harus seukuran ikon toolbar, bulat, dan bertitik putih di tengah; favicon merah muda tidak lolos.
            let w = CGFloat(maxX - minX + 1), h = CGFloat(maxY - minY + 1)
            let fill = CGFloat(count) / (w * h)
            guard w >= 11 * scale, w <= 26 * scale, abs(w - h) <= 3 * scale, fill > 0.5, fill < 0.85,
                  isWhite((minX + maxX) / 2, (minY + maxY) / 2) else { continue }
            let rect = CGRect(x: CGFloat(minX), y: CGFloat(minY), width: w, height: h)
            // Ikon ekstensi ada di kanan; ambil yang paling kanan.
            if rect.minX > (best?.minX ?? -1) { best = rect }
        }
        return best
    }

    static func find(in image: CGImage, scale: CGFloat) -> CGRect? {
        let width = image.width, height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? find(in: pixels, width: width, height: height, scale: scale) : nil
    }
}

/// Langkah panduan, sesuai apa yang sedang terlihat di browser.
enum GuideStep: Equatable {
    /// Ikon Memoir terlihat di toolbar: tinggal diklik.
    case icon
    /// Ikonnya tidak ada di toolbar (belum di-pin, atau tersembunyi karena jendelanya sempit): buka menu puzzle.
    case puzzle
    /// Menu puzzle terbuka dan baris Memoir terlihat.
    case menuRow
    /// Toolbar tidak tampil (layar penuh).
    case hiddenToolbar
    /// Letaknya tidak bisa ditunjuk, jadi dijelaskan dengan kata-kata.
    case words

    struct Situation {
        var iconFound = false
        var menuRowFound = false
        /// Pencarian ikon sudah sempat selesai beberapa kali tanpa hasil.
        var searched = false
        /// Izin Rekam Layar ada, jadi letak ikon bisa dicari.
        var canSearch = true
        var isOnToolbar = true
        /// Tinggi bagian atas browser (tab, toolbar, bookmark); nil bila tidak diketahui.
        var topHeight: CGFloat?
        /// Letak tombol puzzle browser ini bisa diperkirakan.
        var puzzleKnown = true
    }

    /// nil = masih mencari, jangan tampilkan apa pun dulu.
    static func current(_ now: Situation) -> GuideStep? {
        if now.menuRowFound { return .menuRow }
        if now.iconFound { return .icon }
        if let top = now.topHeight, top < 20 { return .hiddenToolbar }
        guard now.puzzleKnown else { return now.searched || !now.canSearch ? .words : nil }
        if !now.isOnToolbar { return .puzzle }
        if !now.canSearch { return .words }
        return now.searched ? .puzzle : nil
    }

    /// Bagian toolbar tempat tombol puzzle berada, relatif terhadap jendela browser.
    static func puzzleArea(windowWidth: CGFloat, topHeight: CGFloat?) -> CGRect {
        // Tab vertikal: toolbar langsung di tepi atas. Selain itu, di bawah barisan tab.
        let centerY: CGFloat = (topHeight ?? 87) < 70 ? 23 : 64
        return CGRect(x: windowWidth - 204, y: centerY - 21, width: 164, height: 42)
    }
}

@MainActor
final class ToolbarGuide: ObservableObject {
    static let shared = ToolbarGuide()

    /// Keterangan dari ekstensi saat ia mulai menunggu klik.
    struct Hint {
        var shortcut = ""
        var isOnToolbar = true
        var topHeight: CGFloat?
    }

    @Published fileprivate private(set) var step = GuideStep.words
    /// Bagian yang disorot di dalam jendela browser (titik asal kiri atas); nil = tanpa sorotan.
    @Published fileprivate private(set) var hole: CGRect?
    @Published fileprivate private(set) var visible = false
    @Published fileprivate private(set) var shortcut = ""
    @Published fileprivate private(set) var arrow = GuideArrowPlace.none

    private static let stripHeight: CGFloat = 150

    private var bundleID = ""
    private var hint = Hint()
    private var onCancel: (() -> Void)?
    private var dimPanel: NSPanel?
    private var cardPanel: NSPanel?
    private var timer: Timer?
    private var scanTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var lastScan = Date.distantPast
    private var misses = 0
    private var windowID: CGWindowID = 0
    private var menuID: CGWindowID = 0
    private var targets: [CGWindowID: SCWindow] = [:]
    /// Jarak ikon dari sudut kanan atas jendela, supaya tetap pas saat jendelanya digeser atau dilebarkan.
    private var iconInset: CGSize?
    /// Letak ikon Memoir di dalam menu puzzle.
    private var menuIcon: CGPoint?

    /// Arc dan Vivaldi menaruh ikon ekstensi di tempat lain (mis. bilah samping): cari di seluruh jendela.
    private var hasStandardToolbar: Bool {
        ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "org.chromium.Chromium"]
            .contains { bundleID.hasPrefix($0) }
    }

    func show(bundleID: String, hint: Hint, onCancel: @escaping () -> Void) {
        hideTask?.cancel()
        stopTracking()
        self.bundleID = bundleID
        self.hint = hint
        self.onCancel = onCancel
        shortcut = hint.shortcut
        visible = false
        forgetWindow()
        windowID = 0
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func hide() {
        guard timer != nil else { return }
        stopTracking()
        onCancel = nil
        visible = false
        targets = [:]
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            self?.dimPanel?.orderOut(nil)
            self?.cardPanel?.orderOut(nil)
        }
    }

    fileprivate func cancel() { onCancel?() }

    private func stopTracking() {
        timer?.invalidate()
        timer = nil
        scanTask?.cancel()
        scanTask = nil
    }

    private func forgetWindow() {
        scanTask?.cancel()
        scanTask = nil
        targets = [:]
        iconInset = nil
        menuIcon = nil
        menuID = 0
        misses = 0
        lastScan = .distantPast
    }

    // MARK: Ikuti jendela browser

    private struct Window {
        let id: CGWindowID
        let frame: CGRect
    }

    private func tick() {
        // Pindah ke aplikasi lain, atau jendelanya di-minimize: panduan minggir, kembali saat browser di depan lagi.
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID,
              let (window, menu) = browserWindows() else {
            if visible {
                visible = false
                dimPanel?.orderOut(nil)
                cardPanel?.orderOut(nil)
            }
            return
        }
        if window.id != windowID {
            forgetWindow()
            windowID = window.id
        }
        if (menu?.id ?? 0) != menuID {
            menuID = menu?.id ?? 0
            menuIcon = nil
            lastScan = .distantPast
        }
        // Cari cepat sampai ketemu, lalu cek sesekali kalau-kalau ikonnya bergeser atau baru di-pin.
        let settled = menu == nil ? iconInset != nil : menuIcon != nil
        if scanTask == nil, Date().timeIntervalSince(lastScan) > (settled ? 1.2 : 0.3) {
            scan(window, menu: menu)
        }

        let situation = GuideStep.Situation(iconFound: iconInset != nil,
                                            menuRowFound: menu != nil && menuIcon != nil,
                                            searched: misses >= 3,
                                            canSearch: CGPreflightScreenCaptureAccess(),
                                            isOnToolbar: hint.isOnToolbar,
                                            topHeight: hint.topHeight,
                                            puzzleKnown: hasStandardToolbar)
        guard let step = GuideStep.current(situation) else { return }
        layout(step, window: window, menu: menu)
    }

    /// Jendela browser paling depan, dan menu kecil di atasnya bila sedang terbuka. Koordinat Quartz.
    private func browserWindows() -> (Window, Window?)? {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier))
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        var menu: Window?
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
            if frame.width > 440, frame.height > 240, info[kCGWindowLayer as String] as? Int == 0 {
                let window = Window(id: id, frame: frame)
                return (window, menu.flatMap { $0.frame.intersects(frame) ? $0 : nil })
            }
            // Urutannya dari depan ke belakang, jadi menu muncul sebelum jendela induknya.
            if menu == nil, frame.width >= 200, frame.width <= 440, frame.height >= 90 {
                menu = Window(id: id, frame: frame)
            }
        }
        return nil
    }

    // MARK: Cari suar

    private func scan(_ window: Window, menu: Window?) {
        lastScan = Date()
        guard CGPreflightScreenCaptureAccess() else { return }
        let height = hasStandardToolbar ? Self.stripHeight : window.frame.height
        scanTask = Task { [weak self] in
            let inMenu: CGPoint?
            if let menu { inMenu = await self?.locate(menu.id, height: menu.frame.height) } else { inMenu = nil }
            let inWindow = await self?.locate(window.id, height: height)
            // Tugas yang dibatalkan sudah digantikan; jangan menyentuh keadaan milik yang baru.
            guard let self, !Task.isCancelled else { return }
            self.scanTask = nil
            self.lastScan = Date()
            guard self.windowID == window.id else { return }
            if self.menuID == (menu?.id ?? 0) { self.menuIcon = inMenu }
            self.iconInset = inWindow.map { CGSize(width: window.frame.width - $0.x, height: $0.y) }
            self.misses = inWindow == nil ? self.misses + 1 : 0
        }
    }

    /// Titik tengah suar di jendela itu (point, dari kiri atas).
    private func locate(_ id: CGWindowID, height: CGFloat) async -> CGPoint? {
        if targets[id] == nil {
            let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard !Task.isCancelled else { return nil }
            targets[id] = content?.windows.first { $0.windowID == id }
        }
        guard let target = targets[id] else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let scale = CGFloat(filter.pointPixelScale)
        let strip = CGRect(x: 0, y: 0, width: filter.contentRect.width, height: min(height, filter.contentRect.height))
        guard strip.width > 1, strip.height > 1 else { return nil }
        let config = SCStreamConfiguration()
        config.sourceRect = strip
        config.width = Int(strip.width * scale)
        config.height = Int(strip.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.colorSpaceName = CGColorSpace.sRGB
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        else { return nil }
        let found = await Task.detached(priority: .userInitiated) { Beacon.find(in: image, scale: scale) }.value
        return found.map { CGPoint(x: $0.midX / scale, y: $0.midY / scale) }
    }

    // MARK: Tata letak

    private func layout(_ next: GuideStep, window: Window, menu: Window?) {
        let quartz = window.frame
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let frame = NSRect(x: quartz.minX, y: primaryHeight - quartz.maxY, width: quartz.width, height: quartz.height)

        var spot: CGRect?
        switch next {
        case .icon:
            if let iconInset {
                let center = CGPoint(x: quartz.width - iconInset.width, y: iconInset.height)
                spot = CGRect(x: center.x - 19, y: center.y - 19, width: 38, height: 38)
            }
        case .puzzle:
            spot = GuideStep.puzzleArea(windowWidth: quartz.width, topHeight: hint.topHeight)
        case .menuRow:
            if let menu, let menuIcon {
                spot = CGRect(x: menu.frame.minX - quartz.minX + 6, y: menu.frame.minY - quartz.minY + menuIcon.y - 22,
                              width: menu.frame.width - 12, height: 44)
            }
        case .hiddenToolbar, .words:
            break
        }

        let dim = dimPanel ?? makePanel(SpotlightView(guide: self), clickable: false)
        let card = cardPanel ?? makePanel(GuideCard(guide: self), clickable: true)
        dimPanel = dim
        cardPanel = card
        if dim.frame != frame { dim.setFrame(frame, display: true) }

        // Kartu di bawah sorotan; untuk baris menu di sebelah kirinya, supaya menunya tidak tertutup.
        // Panahnya tetap menunjuk sasaran walau kartunya tertahan tepi layar.
        let size = GuideCard.size
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) }?.frame ?? frame
        var origin: CGPoint
        var place = GuideArrowPlace.none
        if next == .menuRow, let spot {
            origin = CGPoint(x: spot.minX - size.width - 14, y: spot.midY - GuideCard.bodyMidY)
            place = .trailing
        } else if let spot {
            origin = CGPoint(x: spot.midX - GuideCard.bodyWidth / 2, y: spot.maxY + 6)
        } else {
            origin = CGPoint(x: quartz.width - size.width - 16, y: next == .hiddenToolbar ? 60 : 96)
        }
        let minX = screen.minX + 8 - quartz.minX
        let maxX = max(min(screen.maxX - quartz.minX, quartz.width) - size.width - 8, minX)
        origin.x = min(max(origin.x, minX), maxX)
        if place != .trailing, let spot { place = .top(min(max(spot.midX - origin.x, 26), GuideCard.bodyWidth - 26)) }
        let cardFrame = NSRect(x: frame.minX + origin.x, y: frame.maxY - origin.y - size.height,
                               width: size.width, height: size.height)
        if card.frame != cardFrame { card.setFrame(cardFrame, display: true) }

        if step != next { step = next }
        if hole != spot { hole = spot }
        if arrow != place { arrow = place }
        guard !visible else { return }
        dim.orderFrontRegardless()
        card.orderFrontRegardless()
        visible = true
    }

    private func makePanel<Content: View>(_ view: Content, clickable: Bool) -> NSPanel {
        let panel = GuidePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        // Di atas menu ekstensi browser, tapi tetap di bawah panel notch.
        panel.level = .mainMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // Peredupnya tembus klik: toolbar, menu, dan browsernya sendiri tetap bisa dipakai.
        panel.ignoresMouseEvents = !clickable
        let hosting = GuideHostingView(rootView: view)
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }
}

private final class GuidePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class GuideHostingView<Content: View>: NSHostingView<Content> {
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Tampilan

/// Letak panah pada kartu.
enum GuideArrowPlace: Equatable {
    case none
    /// Di tepi atas, sekian point dari kiri.
    case top(CGFloat)
    /// Di tepi kanan, menunjuk ke menu.
    case trailing
}

/// Peredup seukuran jendela browser dengan lubang di atas bagian yang harus diklik.
private struct SpotlightView: View {
    @ObservedObject var guide: ToolbarGuide
    /// 0 = lubang masih lebar, 1 = sudah mengerucut ke sasarannya.
    @State private var focus: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shown: Bool { guide.visible && guide.hole != nil }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let hole = guide.hole {
                let spread = (1 - focus) * 240
                SpotlightShape(hole: hole, spread: spread)
                    .fill(Color.black.opacity(0.58), style: FillStyle(eoFill: true))
                RoundedRectangle(cornerRadius: SpotlightShape.radius(hole) + spread, style: .continuous)
                    .strokeBorder(Color.white, lineWidth: 2)
                    .frame(width: hole.width + spread * 2, height: hole.height + spread * 2)
                    .position(x: hole.midX, y: hole.midY)
                    .opacity(Double(focus))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .opacity(shown ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: shown)
        .onChange(of: shown, initial: true) { _, now in
            focus = 0
            if now { converge() }
        }
        // Pindah langkah (puzzle -> baris menu): mengerucut lagi, supaya mata ikut berpindah.
        .onChange(of: guide.step) { _, _ in
            guard shown else { return }
            focus = 0.75
            converge()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func converge() {
        guard !reduceMotion else {
            focus = 1
            return
        }
        // Satu putaran setelah nilai awalnya tergambar; kalau tidak, animasinya tidak punya titik berangkat.
        DispatchQueue.main.async {
            withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.6)) { focus = 1 }
        }
    }
}

private struct SpotlightShape: Shape {
    let hole: CGRect
    var spread: CGFloat

    /// Ikon jadi lingkaran, area toolbar jadi kapsul, baris menu bersudut lembut.
    static func radius(_ hole: CGRect) -> CGFloat { hole.width > 220 ? 12 : hole.height / 2 }

    var animatableData: CGFloat {
        get { spread }
        set { spread = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRoundedRect(in: hole.insetBy(dx: -spread, dy: -spread),
                            cornerSize: CGSize(width: Self.radius(hole) + spread, height: Self.radius(hole) + spread),
                            style: .continuous)
        return path
    }
}

/// Kartu petunjuk di dekat sorotan, sewarna panel notch.
private struct GuideCard: View {
    static let bodyWidth: CGFloat = 300
    private static let bodyHeight: CGFloat = 140
    private static let arrowSize: CGFloat = 8
    static let size = CGSize(width: bodyWidth + arrowSize, height: bodyHeight + arrowSize)
    static let bodyMidY = arrowSize + bodyHeight / 2
    @ObservedObject var guide: ToolbarGuide

    private var hasShortcut: Bool { !guide.shortcut.isEmpty }

    private var title: String {
        switch guide.step {
        case .icon: return L10n.guideClickHere
        case .puzzle: return L10n.guideOpenPuzzle
        case .menuRow: return L10n.guidePickMemoir
        case .hiddenToolbar: return hasShortcut ? L10n.guidePress(guide.shortcut) : L10n.guideToolbarHidden
        case .words: return hasShortcut ? L10n.guidePress(guide.shortcut) : L10n.guideClickPink
        }
    }

    private var detail: String {
        switch guide.step {
        case .icon: return L10n.guideClickHereDetail
        case .puzzle: return L10n.guidePuzzleDetail
        case .menuRow: return L10n.guidePickMemoirDetail
        case .hiddenToolbar: return L10n.guideToolbarHiddenDetail
        case .words: return hasShortcut ? L10n.guideOrClickPink : L10n.guideClickPinkDetail
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            card.offset(y: Self.arrowSize)
            switch guide.arrow {
            case .top(let x):
                GuideArrow().fill(Color.black)
                    .frame(width: 18, height: Self.arrowSize + 1)
                    .offset(x: x - 9)
            case .trailing:
                GuideArrow().fill(Color.black)
                    .frame(width: 18, height: Self.arrowSize + 1)
                    .rotationEffect(.degrees(90))
                    .position(x: Self.bodyWidth + Self.arrowSize / 2 - 0.5, y: Self.bodyMidY)
            case .none:
                EmptyView()
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .opacity(guide.visible ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: guide.visible)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .accessibilityElement(children: .contain)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
            Text(detail)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                // Shortcut-nya bekerja dari mana saja, jadi selalu ditawarkan selama belum jadi judulnya.
                if hasShortcut, guide.step == .icon || guide.step == .puzzle {
                    Text(L10n.guideOrPress)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.72))
                    HStack(spacing: 3) {
                        ForEach(Array(HotKeys.keycaps(guide.shortcut).enumerated()), id: \.offset) { _, key in
                            Text(key)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(minWidth: 20, minHeight: 20)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.white.opacity(0.16)))
                        }
                    }
                }
                Spacer(minLength: 0)
                PanelPill(title: L10n.cancel, height: 28) { guide.cancel() }
            }
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 12)
        .frame(width: Self.bodyWidth, height: Self.bodyHeight, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.black))
        .hairline(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentTransition(.opacity)
        .animation(.easeOut(duration: 0.18), value: guide.step)
    }
}

private struct GuideArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
