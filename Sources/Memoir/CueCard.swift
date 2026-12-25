import AppKit
import Combine
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Contekan: dokumen/catatan yang tumbuh dari notch, tepat di bawah kamera, dan bisa digulir otomatis
/// (seperti teleprompter). Tidak pernah ikut rekaman Memoir, dan disembunyikan dari aplikasi
/// berbagi layar sejauh macOS mengizinkan (`sharingType = .none`).
@MainActor
final class CueCardController: NSObject, ObservableObject {
    static let shared = CueCardController()

    private enum Keys {
        static let fontSize = "memoir.cue.fontSize"
        static let opacity = "memoir.cue.opacity"
        static let speed = "memoir.cue.speed"
        static let fileName = "memoir.cue.fileName"
        static let width = "memoir.cue.width"
        static let textHeight = "memoir.cue.textHeight"
    }

    static let fontRange: ClosedRange<CGFloat> = 14...64
    /// Kecepatan gulir (point per detik); 45 = 1×.
    static let speeds: [Double] = [22.5, 33.75, 45, 56.25, 67.5, 90, 112.5]
    static let opacities: [Double] = [1, 0.85, 0.7, 0.55]

    @Published private(set) var isVisible = false
    @Published var text: String = CueCardController.loadSavedText()
    @Published private(set) var fileName: String? = Prefs.string(Keys.fileName)
    @Published var fontSize: CGFloat = {
        let saved = (UserDefaults.standard.object(forKey: Keys.fontSize) as? Double).map { CGFloat($0) } ?? 22
        return min(max(saved, CueCardController.fontRange.lowerBound), CueCardController.fontRange.upperBound)
    }() {
        didSet { Prefs.set(Keys.fontSize, Double(fontSize)) }
    }
    @Published var opacity: Double = (UserDefaults.standard.object(forKey: Keys.opacity) as? Double) ?? 1 {
        didSet { Prefs.set(Keys.opacity, opacity); if !isCovered, !handingOff { panel?.alphaValue = opacity } }
    }
    @Published var speed: Double = (UserDefaults.standard.object(forKey: Keys.speed) as? Double) ?? 45 {
        didSet { Prefs.set(Keys.speed, speed) }
    }
    @Published var width: CGFloat = {
        let saved = (UserDefaults.standard.object(forKey: Keys.width) as? Double).map { CGFloat($0) } ?? 640
        return CueCardController.widths.contains(saved) ? saved : 640
    }() {
        didSet { Prefs.set(Keys.width, Double(width)); layoutPanel() }
    }
    @Published private(set) var textHeight: CGFloat = {
        let saved = (UserDefaults.standard.object(forKey: Keys.textHeight) as? Double).map { CGFloat($0) } ?? 136
        return min(max(saved, CueCardController.heightRange.lowerBound), CueCardController.heightRange.upperBound)
    }() {
        didSet { Prefs.set(Keys.textHeight, Double(textHeight)); layoutPanel() }
    }
    @Published private(set) var notchSize = CGSize(width: 190, height: 32)
    /// Sudah melebar dari notch (untuk animasi buka/tutup).
    @Published private(set) var presented = false
    @Published private(set) var isHovered = false
    /// Teks dan tombolnya terlihat; dipisah dari `presented` supaya isinya bisa melebur sebelum bentuknya berubah.
    @Published private(set) var contentShown = false
    /// Dipanggil saat contekan dibuka. true = panel notch sedang terbuka dan bentuknya yang berubah menjadi
    /// contekan (seukuran parameternya); setelah pas, ia memanggil `reveal()`.
    var onShow: ((NotchHandoff) -> Bool)?
    /// Dipanggil saat contekan ditutup lewat tombolnya: panel notch mengambil alih bentuk seukuran ini, lalu membuka Beranda.
    var onReturn: ((NotchHandoff) -> Void)?
    @Published var isScrolling = false
    @Published var isEditing = false {
        didSet { if isEditing { isScrolling = false } }
    }
    /// Dinaikkan untuk meminta teks digulir kembali ke atas.
    @Published private(set) var scrollTopToken = 0

    private var panel: CueCardPanel?
    private var saveSub: AnyCancellable?
    private var isCovered = false
    private var menuOpen = false
    private var lastInside = Date.distantPast
    private var trackTimer: Timer?
    private var hideTask: Task<Void, Never>?
    /// Bentuk hitamnya sedang dipindahtangankan dengan panel notch; ukurannya tidak boleh berubah dulu.
    private var handingOff = false

    private override init() {
        super.init()
        saveSub = $text
            .dropFirst()
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { Self.saveText($0) }
    }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        hideTask?.cancel()
        layoutPanel()
        isVisible = true
        let target = NotchHandoff(size: CGSize(width: width, height: notchSize.height + textHeight
                                      + (text.isEmpty ? Self.controlsHeight : Self.bottomPadding)),
                                  bottomRadius: text.isEmpty ? 34 : 26)
        if onShow?(target) == true {
            // Panel notch ada di atasnya dan sedang menyusut ke ukuran ini; contekan menunggu di belakang.
            handingOff = true
            panel.alphaValue = 0
            withoutAnimation {
                isHovered = false
                contentShown = false
                presented = true
            }
            panel.orderFrontRegardless()
            return
        }
        panel.alphaValue = isCovered ? 0 : opacity
        panel.orderFrontRegardless()
        setTracking(true)
        withAnimation(Motion.open) {
            presented = true
            contentShown = true
        }
    }

    /// Panel notch sudah seukuran contekan: tukar posisi, lalu isinya muncul.
    func reveal() {
        guard isVisible, handingOff, let panel else { return }
        handingOff = false
        panel.alphaValue = 1
        fade(to: opacity, duration: 0.3)
        setTracking(true)
        withAnimation(.easeOut(duration: 0.3)) { contentShown = true }
    }

    /// Tombol tutup: isi melebur, lalu bentuknya diteruskan ke panel notch yang mekar menjadi Beranda.
    func close() {
        guard isVisible, !handingOff, !isCovered, let onReturn, let panel else {
            if !handingOff { hide() }
            return
        }
        handingOff = true
        isScrolling = false
        // Ukuran dikunci sebelum mode tulis dimatikan.
        isHovered = true
        isEditing = false
        setTracking(false)
        panel.ignoresMouseEvents = true
        Self.saveText(text)
        fade(to: 1, duration: 0.12)
        withAnimation(.easeIn(duration: 0.14)) { contentShown = false }
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled, let self else { return }
            onReturn(NotchHandoff(size: self.shapeSize, bottomRadius: self.showsControls ? 34 : 26))
            // Beri waktu panel notch tergambar di atasnya sebelum jendela ini dilepas.
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard !Task.isCancelled else { return }
            self.panel?.orderOut(nil)
            self.withoutAnimation {
                self.presented = false
                self.isHovered = false
            }
            self.isVisible = false
            self.handingOff = false
        }
    }

    private func fade(to alpha: Double, duration: Double) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            panel?.animator().alphaValue = alpha
        }
    }

    private func withoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    func hide() {
        hideTask?.cancel()
        handingOff = false
        isScrolling = false
        isEditing = false
        isVisible = false
        setTracking(false)
        panel?.ignoresMouseEvents = true
        withAnimation(Motion.close) {
            presented = false
            contentShown = false
            isHovered = false
        }
        // Jendelanya baru dilepas setelah animasi menyusut ke notch selesai.
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard !Task.isCancelled, let self, !self.isVisible else { return }
            self.panel?.orderOut(nil)
        }
        Self.saveText(text)
    }

    func toggleScroll() {
        if isEditing { isEditing = false }
        isScrolling.toggle()
    }

    func scrollToTop() { scrollTopToken &+= 1 }

    func adjustFont(_ delta: CGFloat) {
        fontSize = min(max(fontSize + delta, Self.fontRange.lowerBound), Self.fontRange.upperBound)
    }

    private var speedIndex: Int {
        Self.speeds.indices.min { abs(Self.speeds[$0] - speed) < abs(Self.speeds[$1] - speed) } ?? 2
    }

    func stepSpeed(_ delta: Int) {
        speed = Self.speeds[min(max(speedIndex + delta, 0), Self.speeds.count - 1)]
    }

    var speedLabel: String { String(format: "%g×", Self.speeds[speedIndex] / 45) }

    func startWriting() {
        isEditing = true
        panel?.makeKeyAndOrderFront(nil)
    }

    // MARK: Dokumen

    func openDocument() {
        let open = NSOpenPanel()
        open.allowsMultipleSelection = false
        open.canChooseDirectories = false
        open.allowedContentTypes = [.text, .plainText, .rtf, .rtfd, .pdf, .html]
            + ["md", "markdown", "docx", "doc", "odt"].compactMap { UTType(filenameExtension: $0) }
        open.level = .modalPanel
        NSApp.activate()
        open.begin { [weak self] response in
            guard response == .OK, let url = open.url else { return }
            Task { @MainActor in self?.load(url) }
        }
    }

    func load(_ url: URL) {
        do {
            text = try Self.readText(from: url)
            fileName = url.lastPathComponent
            Prefs.set(Keys.fileName, fileName)
            isEditing = false
            isScrolling = false
            scrollToTop()
            Self.saveText(text)
        } catch {
            Log.capture.error("contekan gagal dibuka: \(error.localizedDescription, privacy: .public)")
            NSSound.beep()
        }
    }

    /// Isi teks dokumen: .txt/.md apa adanya, .pdf lewat PDFKit, sisanya (.rtf, .docx, .doc, .odt, .html)
    /// lewat pembaca dokumen bawaan macOS. Format diambil sebagai teks polos supaya mudah dibaca besar.
    nonisolated static func readText(from url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            guard let document = PDFDocument(url: url), let string = document.string else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return string
        }
        if ["txt", "text", "md", "markdown", "csv", "log", ""].contains(ext) {
            if let string = try? String(contentsOf: url, encoding: .utf8) { return string }
            var encoding = String.Encoding.utf8
            return try String(contentsOf: url, usedEncoding: &encoding)
        }
        if let attributed = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
            return attributed.string
        }
        var encoding = String.Encoding.utf8
        return try String(contentsOf: url, usedEncoding: &encoding)
    }

    private nonisolated static var storeURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Memoir", isDirectory: true)
            .appendingPathComponent("contekan.txt")
    }

    private nonisolated static func loadSavedText() -> String {
        guard let url = storeURL else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    private nonisolated static func saveText(_ text: String) {
        guard let url = storeURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: Jendela

    static let topRadius: CGFloat = 16
    static let controlsHeight: CGFloat = 46
    static let bottomPadding: CGFloat = 14
    static let widths: [CGFloat] = [560, 640, 760]
    static let heightRange: ClosedRange<CGFloat> = 80...420

    /// Kontrol tampil saat kursor di panel, sedang menulis, atau belum ada teks. Selain itu hanya teksnya yang terlihat.
    var showsControls: Bool { isHovered || isEditing || text.isEmpty }

    /// Ukuran bentuk hitamnya sekarang (tanpa lengkungan atas). Saat belum dibuka = seukuran notch.
    var shapeSize: CGSize {
        guard presented else { return CGSize(width: notchSize.width, height: notchSize.height) }
        return CGSize(width: width,
                      height: notchSize.height + textHeight + (showsControls ? Self.controlsHeight : Self.bottomPadding))
    }

    private static var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func makePanel() -> CueCardPanel {
        let panel = CueCardPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        // isFloatingPanel sebelum level (lihat NotchController). Satu tingkat di bawah panel notch utama,
        // supaya indikator rekam tetap terlihat di atasnya.
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        // Jendela sendiri (bukan bagian panel notch), jadi tetap tidak terekam walau "notch ikut terekam" menyala.
        panel.sharingType = .none
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        let hosting = CueHostingView(rootView: CueCardView(cue: self))
        hosting.sizingOptions = []
        panel.contentView = hosting
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutPanel() }
        }
        for (name, open) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.menuOpen = open }
            }
        }
        return panel
    }

    /// Tempelkan ke tepi atas layar, tepat di tengah notch. Tingginya selalu cukup untuk keadaan paling besar.
    private func layoutPanel() {
        guard let panel, let screen = Self.screen else { return }
        let inset = screen.safeAreaInsets.top
        if inset > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notchSize = CGSize(width: screen.frame.width - left.width - right.width, height: inset)
        } else {
            notchSize = CGSize(width: 112, height: 24)
        }
        let size = CGSize(width: width + Self.topRadius * 2,
                          height: notchSize.height + textHeight + Self.controlsHeight)
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    func setTextHeight(_ height: CGFloat) {
        textHeight = min(max(height, Self.heightRange.lowerBound), Self.heightRange.upperBound)
    }

    /// Panel notch utama sedang terbuka: contekan minggir dulu, lalu kembali saat panel itu menutup.
    func setCovered(_ covered: Bool) {
        guard isCovered != covered else { return }
        isCovered = covered
        guard isVisible, !handingOff else { return }
        fade(to: covered ? 0 : opacity, duration: 0.15)
        trackMouse()
    }

    private func setTracking(_ on: Bool) {
        trackTimer?.invalidate()
        trackTimer = nil
        guard on else { return }
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackMouse() }
        }
        RunLoop.main.add(timer, forMode: .common)
        trackTimer = timer
    }

    /// Kontrol muncul begitu kursor masuk dan hilang 0,4 detik setelah keluar. Di luar bentuknya, klik diteruskan ke aplikasi lain.
    private func trackMouse() {
        guard let panel, isVisible, !handingOff else { return }
        guard !isCovered else {
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
            return
        }
        let size = shapeSize
        let rect = NSRect(x: panel.frame.midX - size.width / 2, y: panel.frame.maxY - size.height,
                          width: size.width, height: size.height + 4)
        let inside = rect.contains(NSEvent.mouseLocation)
        let pressed = NSEvent.pressedMouseButtons != 0
        if inside || !pressed {
            if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        }
        if inside {
            lastInside = Date()
            if !isHovered { withAnimation(Motion.open) { isHovered = true } }
        } else if isHovered, !pressed, !menuOpen, Date().timeIntervalSince(lastInside) > 0.4 {
            withAnimation(Motion.close) { isHovered = false }
        }
    }
}

private final class CueCardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // Panel ini menempel di tepi atas layar; jangan digeser macOS ke bawah menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class CueHostingView<Content: View>: NSHostingView<Content> {
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Tampilan

/// Contekan yang tumbuh dari notch: teks di tengah, baris yang dibaca terang, baris lain redup.
private struct CueCardView: View {
    @ObservedObject var cue: CueCardController
    @State private var dropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shape: NotchShape {
        NotchShape(topRadius: cue.presented ? CueCardController.topRadius : 6,
                   bottomRadius: cue.presented ? (cue.showsControls ? 34 : 26) : 9)
    }

    var body: some View {
        let size = cue.shapeSize
        ZStack(alignment: .top) {
            shape.fill(Color(white: dropTargeted ? 0.12 : 0))
            if cue.presented {
                content
                    .opacity(cue.contentShown ? 1 : 0)
                    .blur(radius: cue.contentShown || reduceMotion ? 0 : 12)
                    .scaleEffect(cue.contentShown || reduceMotion ? 1 : 0.95, anchor: .top)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width + (cue.presented ? CueCardController.topRadius : 6) * 2,
               height: size.height, alignment: .top)
        .clipShape(shape)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in cue.load(url) }
            }
            return true
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            // Menu dan tombol ada di kiri-kanan notch, jadi teks tidak bergeser saat kontrol muncul.
            header
                .frame(height: cue.notchSize.height)
                .opacity(cue.showsControls ? 1 : 0)
                .allowsHitTesting(cue.showsControls)
            ZStack {
                CueTextView(cue: cue)
                    .mask { focusMask }
                    .hoverCursor(.text, active: cue.isEditing)
                if cue.text.isEmpty && !cue.isEditing { emptyState }
            }
            .frame(height: cue.textHeight)
            .padding(.horizontal, 20)
            controls
                .frame(height: CueCardController.controlsHeight)
                .opacity(cue.showsControls ? 1 : 0)
                .allowsHitTesting(cue.showsControls)
        }
        .frame(width: cue.width)
    }

    /// Pita terang di tengah = baris yang sedang dibaca.
    private var focusMask: some View {
        let dim = cue.isEditing ? 1 : 0.34
        let edge = cue.isEditing ? 1.0 : 0
        return LinearGradient(stops: [
            .init(color: .black.opacity(edge), location: 0),
            .init(color: .black.opacity(dim), location: 0.14),
            .init(color: .black.opacity(dim), location: 0.33),
            .init(color: .black, location: 0.39),
            .init(color: .black, location: 0.66),
            .init(color: .black.opacity(dim), location: 0.72),
            .init(color: .black.opacity(dim), location: 0.86),
            .init(color: .black.opacity(edge), location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }

    private var header: some View {
        HStack(spacing: 4) {
            documentMenu
            Spacer(minLength: 0)
            icon(cue.isEditing ? "checkmark" : "pencil", on: cue.isEditing,
                 help: cue.isEditing ? L10n.cueDone : L10n.cueEdit) {
                if cue.isEditing { cue.isEditing = false } else { cue.startWriting() }
            }
            icon("xmark", help: L10n.bubbleClose) { cue.close() }
        }
        .padding(.horizontal, 12)
    }

    private var documentMenu: some View {
        Menu {
            Button(L10n.cueOpen) { cue.openDocument() }
            Button(L10n.cueToTop) { cue.scrollToTop() }
            Divider()
            Picker(L10n.cueWidth, selection: $cue.width) {
                ForEach(CueCardController.widths, id: \.self) { Text("\(Int($0))").tag($0) }
            }
            Picker(L10n.cueOpacity, selection: $cue.opacity) {
                ForEach(CueCardController.opacities, id: \.self) { Text("\(Int($0 * 100))%").tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "doc.text").font(.system(size: 10, weight: .medium))
                Text(cue.fileName ?? L10n.cueTitle)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
            }
            .foregroundColor(.white.opacity(0.75))
            .frame(maxWidth: max((cue.width - cue.notchSize.width) / 2 - 126, 56), alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .hoverCursor(.pointer)
        .tip(L10n.cueSettings)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            icon("backward.end.fill", help: L10n.cueToTop) { cue.scrollToTop() }
            Button { cue.toggleScroll() } label: {
                HStack(spacing: 5) {
                    Image(systemName: cue.isScrolling ? "pause.fill" : "play.fill").font(.system(size: 10))
                    Text(cue.isScrolling ? L10n.pause : L10n.cuePlay).font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(cue.isScrolling ? .white : .black)
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(Capsule().fill(Color.white.opacity(cue.isScrolling ? 0.18 : 0.92)))
                .contentShape(Capsule())
            }
            .buttonStyle(.notch)
            .disabled(cue.text.isEmpty)
            .tip(cue.isScrolling ? L10n.cueStopScroll : L10n.cueStartScroll)
            Spacer(minLength: 8)
            stepper(cue.speedLabel, help: L10n.cueSpeed,
                    down: { cue.stepSpeed(-1) }, up: { cue.stepSpeed(1) })
            stepper("Aa \(Int(cue.fontSize))", help: L10n.cueTextSize,
                    down: { cue.adjustFont(-2) }, up: { cue.adjustFont(2) })
        }
        .padding(.horizontal, 24)
        .overlay(alignment: .bottom) {
            // Tarik ke bawah / atas untuk mengubah tinggi teks.
            ZStack {
                HeightGrip(cue: cue)
                Capsule().fill(Color.white.opacity(0.3)).frame(width: 34, height: 4).allowsHitTesting(false)
            }
            .frame(width: 70, height: 12)
            .hoverCursor(.slideY)
            .tip(L10n.cueResize)
        }
    }

    private func stepper(_ title: String, help: String, down: @escaping () -> Void,
                         up: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            stepButton("minus", help: help, action: down)
            Text(title)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundColor(.white)
                .frame(minWidth: 38)
            stepButton("plus", help: help, action: up)
        }
        .frame(height: 26)
        .background(Capsule().fill(Color.white.opacity(0.1)))
        .tip(help)
    }

    private func stepButton(_ name: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.white.opacity(0.8))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .accessibilityLabel("\(help) \(name == "plus" ? "+" : "−")")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text(L10n.cueEmpty)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.55))
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                pill(L10n.cueOpen) { cue.openDocument() }
                pill(L10n.cueWrite) { cue.startWriting() }
            }
        }
        .padding(.horizontal, 20)
    }

    private func icon(_ name: String, on: Bool = false, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(on ? .black : .white.opacity(0.8))
                .frame(width: 24, height: 24)
                .background(Circle().fill(on ? Color.white.opacity(0.9) : Color.white.opacity(0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .accessibilityLabel(help)
        .tip(help)
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.14)))
                .contentShape(Capsule())
        }
        .buttonStyle(.notch)
    }
}

/// Pegangan bawah untuk mengubah tinggi area teks (tepi atas tetap menempel di notch).
private struct HeightGrip: NSViewRepresentable {
    let cue: CueCardController

    final class GripView: NSView {
        weak var cue: CueCardController?
        private var start: (mouseY: CGFloat, height: CGFloat)?

        override func mouseDown(with event: NSEvent) {
            guard let cue else { return }
            start = (NSEvent.mouseLocation.y, cue.textHeight)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            cue?.setTextHeight(start.height + start.mouseY - NSEvent.mouseLocation.y)
        }

        override func mouseUp(with event: NSEvent) { start = nil }
    }

    func makeNSView(context: Context) -> GripView {
        let view = GripView()
        view.cue = cue
        return view
    }

    func updateNSView(_ nsView: GripView, context: Context) {}
}

// MARK: - Teks + gulir otomatis

private struct CueTextView: NSViewRepresentable {
    @ObservedObject var cue: CueCardController

    func makeCoordinator() -> Coordinator { Coordinator(cue: cue) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        if let textView = scroll.documentView as? NSTextView {
            textView.drawsBackground = false
            textView.isRichText = false
            textView.importsGraphics = false
            textView.allowsUndo = true
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            textView.isAutomaticTextReplacementEnabled = false
            textView.textContainerInset = NSSize(width: 12, height: readingInset)
            textView.insertionPointColor = .white
            textView.isEditable = false
            textView.isSelectable = false
            textView.string = cue.text
            textView.delegate = context.coordinator
            context.coordinator.textView = textView
        }
        context.coordinator.scrollView = scroll
        context.coordinator.applyStyle(fontSize: cue.fontSize)
        context.coordinator.topToken = cue.scrollTopToken
        return scroll
    }

    /// Ruang kosong di atas & bawah teks supaya baris pertama dan terakhir bisa sampai ke pita terang di tengah.
    private var readingInset: CGFloat { cue.isEditing ? 8 : (cue.textHeight * 0.4).rounded() }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        guard let textView = coordinator.textView else { return }
        if textView.textContainerInset.height != readingInset {
            textView.textContainerInset = NSSize(width: 12, height: readingInset)
        }
        if textView.string != cue.text {
            textView.string = cue.text
            coordinator.applyStyle(fontSize: cue.fontSize)
        } else if coordinator.fontSize != cue.fontSize {
            coordinator.applyStyle(fontSize: cue.fontSize)
        }
        if coordinator.wasEditing != cue.isEditing {
            coordinator.wasEditing = cue.isEditing
            textView.isEditable = cue.isEditing
            textView.isSelectable = cue.isEditing
            if cue.isEditing {
                textView.window?.makeKeyAndOrderFront(nil)
                textView.window?.makeFirstResponder(textView)
            } else if textView.window?.firstResponder === textView {
                textView.window?.makeFirstResponder(nil)
            }
        }
        if coordinator.topToken != cue.scrollTopToken {
            coordinator.topToken = cue.scrollTopToken
            coordinator.scroll(to: 0)
        }
        coordinator.setScrolling(cue.isScrolling, speed: cue.speed)
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.setScrolling(false, speed: 0)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let cue: CueCardController
        weak var textView: NSTextView?
        weak var scrollView: NSScrollView?
        var fontSize: CGFloat = 0
        var topToken = 0
        var wasEditing = false

        private var timer: Timer?
        private var speed: Double = 0
        private var lastTick: CFTimeInterval = 0
        /// Posisi gulir sendiri (pecahan point), supaya kecepatan rendah tidak tersendat karena pembulatan piksel.
        private var position: CGFloat = 0

        init(cue: CueCardController) { self.cue = cue }

        func textDidChange(_ notification: Notification) {
            guard let textView, cue.text != textView.string else { return }
            cue.text = textView.string
        }

        func applyStyle(fontSize size: CGFloat) {
            fontSize = size
            guard let textView else { return }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = (size * 0.28).rounded()
            paragraph.alignment = .center
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size, weight: .medium),
                .foregroundColor: NSColor.white,
                .paragraphStyle: paragraph,
            ]
            textView.typingAttributes = attributes
            textView.defaultParagraphStyle = paragraph
            if let storage = textView.textStorage {
                storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
            }
        }

        func setScrolling(_ on: Bool, speed: Double) {
            self.speed = speed
            if on, timer == nil {
                if maxOffset > 0, currentOffset >= maxOffset - 1 { scroll(to: 0) }
                position = currentOffset
                lastTick = CACurrentMediaTime()
                let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tick() }
                }
                RunLoop.main.add(timer, forMode: .common)
                self.timer = timer
            } else if !on, let timer {
                timer.invalidate()
                self.timer = nil
            }
        }

        func scroll(to y: CGFloat) {
            guard let scrollView else { return }
            let clip = scrollView.contentView
            position = min(max(y, 0), maxOffset)
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: position))
            scrollView.reflectScrolledClipView(clip)
        }

        private var currentOffset: CGFloat { scrollView?.contentView.bounds.origin.y ?? 0 }

        private var maxOffset: CGFloat {
            guard let scrollView, let document = scrollView.documentView else { return 0 }
            return max(document.frame.height - scrollView.contentView.bounds.height, 0)
        }

        private func tick() {
            let now = CACurrentMediaTime()
            let dt = min(now - lastTick, 0.1)
            lastTick = now
            // Bila Anda menggulir manual di tengah jalan, lanjutkan dari posisi itu.
            if abs(currentOffset - position) > 2 { position = currentOffset }
            let limit = maxOffset
            scroll(to: position + CGFloat(speed * dt))
            if position >= limit {
                cue.isScrolling = false
            }
        }
    }
}

// MARK: - Tombol di notch

struct CueCardToggle: View {
    @ObservedObject private var cue = CueCardController.shared
    var large = false

    var body: some View {
        Button { cue.toggle() } label: {
            Image(systemName: "doc.text")
                .font(.system(size: large ? 13 : 11, weight: large ? .semibold : .medium))
                .foregroundColor(cue.isVisible ? .black : .white)
                .frame(width: large ? 36 : 24, height: large ? 36 : 24)
                .background(Circle().fill(cue.isVisible ? Color.white.opacity(0.9)
                                                        : Color.white.opacity(large ? 0.14 : 0.12)))
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: large ? Theme.hairlineWidth : 0))
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .animation(.easeOut(duration: 0.15), value: cue.isVisible)
        .accessibilityLabel(L10n.cueTitle)
        .tip(L10n.cueHelp)
    }
}
