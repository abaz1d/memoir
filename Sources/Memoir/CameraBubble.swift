import AppKit
import AVFoundation
import Combine
import SwiftUI
import VideoToolbox

// MARK: - Model bubble

enum BubbleShape: String, CaseIterable, Sendable {
    case circle, rounded

    /// Jari-jari sudut bentuk kotak membulat, relatif terhadap sisi bubble.
    static let cornerFraction: CGFloat = 0.2

    /// Jarak titik ke pusat bubble menurut bentuknya: jari-jari untuk lingkaran, setengah sisi untuk kotak.
    func reach(from center: CGPoint, to point: CGPoint) -> CGFloat {
        let dx = abs(point.x - center.x)
        let dy = abs(point.y - center.y)
        return self == .circle ? hypot(dx, dy) : max(dx, dy)
    }

    /// Apakah titik ada di tepi yang bisa ditarik untuk mengubah ukuran.
    func isEdge(_ point: CGPoint, side: CGFloat, thickness: CGFloat = 16) -> Bool {
        reach(from: CGPoint(x: side / 2, y: side / 2), to: point) > side / 2 - thickness
    }
}

enum BubbleSizePreset: Int, CaseIterable {
    case small = 140, medium = 200, large = 280

    var side: CGFloat { CGFloat(rawValue) }

    var title: String {
        switch self {
        case .small: return L10n.bubbleSizeSmall
        case .medium: return L10n.bubbleSizeMedium
        case .large: return L10n.bubbleSizeLarge
        }
    }
}

/// Gambar kamera terbaru + posisi bubble di layar, dibaca `CaptureEngine` dari antrean capture.
struct CameraOverlaySnapshot {
    let image: CGImage
    /// Bingkai bubble (koordinat global Quartz: titik asal kiri-atas, satuan point).
    let frame: CGRect
    /// Bingkai layar tempat bubble berada (Quartz).
    let screenFrame: CGRect
    let shape: BubbleShape
    let mirrored: Bool
}

// MARK: - Kamera bubble

/// Sesi kamera khusus bubble: satu sumber untuk pratinjau di layar dan frame yang ditempel ke rekaman.
/// Terpisah dari `MirrorCamera` supaya Cermin dan bubble bisa dibuka/ditutup sendiri-sendiri.
final class BubbleCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let shared = BubbleCamera()

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "memoir.bubble.session")
    private let frameQueue = DispatchQueue(label: "memoir.bubble.frames", qos: .userInitiated)
    private let output = AVCaptureVideoDataOutput()
    private var outputAdded = false
    private var currentDeviceID: String?

    private let lock = NSLock()
    private var active = false
    private var latestImage: CGImage?
    private var geometry: (frame: CGRect, screen: CGRect, shape: BubbleShape, mirrored: Bool)?

    /// Kamera bawaan, kamera USB, dan Continuity Camera (iPhone).
    static func availableCameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    /// Nyalakan kamera `deviceID` (nil atau tidak terhubung = kamera bawaan). `done(false)` bila tidak ada kamera.
    func start(deviceID: String?, done: @escaping @Sendable (Bool) -> Void) {
        sessionQueue.async { [self] in
            let device = deviceID.flatMap { AVCaptureDevice(uniqueID: $0) } ?? MirrorCamera.frontCamera()
            guard let device else {
                DispatchQueue.main.async { done(false) }
                return
            }
            session.beginConfiguration()
            if currentDeviceID != device.uniqueID || session.inputs.isEmpty {
                session.inputs.forEach { session.removeInput($0) }
                currentDeviceID = nil
                if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                    session.addInput(input)
                    currentDeviceID = device.uniqueID
                }
            }
            session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
            if !outputAdded {
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: frameQueue)
                if session.canAddOutput(output) {
                    session.addOutput(output)
                    outputAdded = true
                }
            }
            // Frame mentah tidak dicerminkan; pencerminan dilakukan saat ditempel sesuai pilihan bubble.
            if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            session.commitConfiguration()

            let ok = !session.inputs.isEmpty
            lock.lock()
            active = ok
            if !ok { latestImage = nil }
            lock.unlock()
            if ok, !session.isRunning { session.startRunning() }
            DispatchQueue.main.async { done(ok) }
        }
    }

    func stop() {
        lock.lock()
        active = false
        latestImage = nil
        geometry = nil
        lock.unlock()
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func setGeometry(frame: CGRect, screen: CGRect, shape: BubbleShape, mirrored: Bool) {
        lock.lock()
        geometry = (frame, screen, shape, mirrored)
        lock.unlock()
    }

    /// nil bila bubble tidak tampil / kamera belum mengirim gambar.
    func overlay() -> CameraOverlaySnapshot? {
        lock.lock(); defer { lock.unlock() }
        guard active, let image = latestImage, let g = geometry else { return nil }
        return CameraOverlaySnapshot(image: image, frame: g.frame, screenFrame: g.screen,
                                     shape: g.shape, mirrored: g.mirrored)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image)
        guard let image else { return }
        lock.lock()
        if active { latestImage = image }
        lock.unlock()
    }
}

// MARK: - Penempatan & gambar di video

enum CameraOverlayLayout {
    /// Bingkai bubble di dalam frame video (piksel, titik asal kiri-atas).
    ///
    /// - Bubble di atas area yang direkam (layar penuh, atau di atas jendela yang direkam): posisinya persis sama.
    /// - Bubble di luar area itu (mis. merekam satu jendela, bubble di pojok layar): posisinya relatif terhadap
    ///   layarnya, jadi bubble di kanan-bawah layar tetap muncul di kanan-bawah video.
    static func rect(bubble: CGRect, screen: CGRect, source: CGRect, videoSize: CGSize) -> CGRect? {
        guard bubble.width > 0, bubble.height > 0,
              source.width > 1, source.height > 1,
              videoSize.width > 1, videoSize.height > 1 else { return nil }
        let sx = videoSize.width / source.width
        let sy = videoSize.height / source.height
        let center: CGPoint
        if source.contains(CGPoint(x: bubble.midX, y: bubble.midY)) {
            center = CGPoint(x: (bubble.midX - source.minX) * sx, y: (bubble.midY - source.minY) * sy)
        } else if screen.width > 0, screen.height > 0 {
            center = CGPoint(x: (bubble.midX - screen.minX) / screen.width * videoSize.width,
                             y: (bubble.midY - screen.minY) / screen.height * videoSize.height)
        } else {
            return nil
        }
        // Bubble tidak boleh menutupi hampir seluruh video (mis. merekam jendela kecil).
        let side = min(bubble.width * min(sx, sy), min(videoSize.width, videoSize.height) * 0.45)
        var rect = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        rect.origin.x = min(max(rect.minX, 0), videoSize.width - side)
        rect.origin.y = min(max(rect.minY, 0), videoSize.height - side)
        return rect
    }
}

enum CameraOverlayRenderer {
    /// Gambar bubble ke `ctx` yang sudah dibalik (y ke bawah, satuan piksel video).
    static func draw(_ overlay: CameraOverlaySnapshot, sourceBounds: CGRect, videoSize: CGSize, in ctx: CGContext) {
        guard let rect = CameraOverlayLayout.rect(bubble: overlay.frame, screen: overlay.screenFrame,
                                                  source: sourceBounds, videoSize: videoSize) else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // Balik lagi secara lokal supaya CGImage tidak tergambar terbalik.
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        let local = CGRect(origin: .zero, size: rect.size)
        let radius = rect.width * BubbleShape.cornerFraction
        let path = overlay.shape == .circle
            ? CGPath(ellipseIn: local, transform: nil)
            : CGPath(roundedRect: local, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.addPath(path)
        ctx.clip()
        if overlay.mirrored {
            ctx.translateBy(x: rect.width, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }
        let iw = CGFloat(overlay.image.width)
        let ih = CGFloat(overlay.image.height)
        guard iw > 0, ih > 0 else { return }
        let fill = max(rect.width / iw, rect.height / ih)
        let size = CGSize(width: iw * fill, height: ih * fill)
        ctx.interpolationQuality = .medium
        ctx.draw(overlay.image, in: CGRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2,
                                           width: size.width, height: size.height))
    }
}

// MARK: - Jendela bubble

/// Bubble kamera yang melayang di atas semua jendela (termasuk app layar penuh) dan bisa digeser.
/// Selama tampil, gambarnya ikut ditempel ke rekaman video (layar penuh, aplikasi, jendela).
@MainActor
final class CameraBubbleController: NSObject, ObservableObject {
    static let shared = CameraBubbleController()

    private enum Keys {
        static let shape = "memoir.bubble.shape"
        static let mirror = "memoir.bubble.mirror"
        static let camera = "memoir.bubble.camera"
        static let side = "memoir.bubble.side"
        static let x = "memoir.bubble.x"
        static let y = "memoir.bubble.y"
    }

    private static let minSide: CGFloat = 100
    private static let maxSide: CGFloat = 560
    private static let edgeMargin: CGFloat = 20

    @Published private(set) var isVisible = false
    @Published var shape: BubbleShape = Prefs.raw(Keys.shape, default: BubbleShape.circle) {
        didSet { Prefs.set(Keys.shape, shape.rawValue); applyLook() }
    }
    @Published var mirrored: Bool = Prefs.bool(Keys.mirror, default: true) {
        didSet { Prefs.set(Keys.mirror, mirrored); applyLook() }
    }
    @Published var cameraID: String? = Prefs.string(Keys.camera) {
        didSet { Prefs.set(Keys.camera, cameraID); if isVisible { startCamera() } }
    }

    private var side: CGFloat
    private var panel: BubblePanel?
    private var content: BubbleContentView?
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    private var resizeStart: (center: NSPoint, side: CGFloat, distance: CGFloat)?

    private override init() {
        let saved = UserDefaults.standard.object(forKey: Keys.side) as? Double
        side = min(max(CGFloat(saved ?? Double(BubbleSizePreset.medium.side)), Self.minSide), Self.maxSide)
        super.init()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settle() }
        }
    }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { _ in
                Task { @MainActor in self.show() }
            }
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setFrame(restoredFrame(), display: true)
        panel.orderFrontRegardless()
        isVisible = true
        applyLook()
        startCamera()
        pushGeometry()
    }

    func hide() {
        panel?.orderOut(nil)
        BubbleCamera.shared.stop()
        isVisible = false
    }

    // MARK: Kamera

    private func startCamera() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            content?.state = .denied
            return
        }
        content?.state = .loading
        BubbleCamera.shared.start(deviceID: cameraID) { ok in
            Task { @MainActor in
                guard self.isVisible else { BubbleCamera.shared.stop(); return }
                self.content?.state = ok ? .live : .noCamera
                self.pushGeometry()
            }
        }
    }

    // MARK: Ukuran, bentuk, posisi

    private func setSide(_ value: CGFloat) {
        let newSide = min(max(value, Self.minSide), Self.maxSide)
        side = newSide
        Prefs.set(Keys.side, Double(newSide))
        guard let panel else { return }
        // Ukuran berubah dari tengah, lalu dijaga tetap di dalam layar.
        let old = panel.frame
        let frame = NSRect(x: old.midX - newSide / 2, y: old.midY - newSide / 2, width: newSide, height: newSide)
        panel.setFrame(clamped(frame, snap: false), display: true)
        saveOrigin()
        pushGeometry()
    }

    private func applyLook() {
        content?.shape = shape
        content?.mirrored = mirrored
        pushGeometry()
    }

    private func restoredFrame() -> NSRect {
        let size = NSSize(width: side, height: side)
        if let x = UserDefaults.standard.object(forKey: Keys.x) as? Double,
           let y = UserDefaults.standard.object(forKey: Keys.y) as? Double {
            let frame = NSRect(origin: NSPoint(x: x, y: y), size: size)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) {
                return clamped(frame, snap: false)
            }
        }
        // Default: kiri-bawah layar ber-notch (atau layar utama).
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSRect(x: visible.minX + Self.edgeMargin, y: visible.minY + Self.edgeMargin,
                      width: side, height: side)
    }

    /// Jaga bubble di dalam area layar; bila dekat tepi (`snap`), tempelkan rapi ke tepi itu.
    private func clamped(_ frame: NSRect, snap: Bool) -> NSRect {
        let center = NSPoint(x: frame.midX, y: frame.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) }
            ?? NSScreen.screens.max { $0.visibleFrame.intersection(frame).area < $1.visibleFrame.intersection(frame).area }
        guard let area = screen?.visibleFrame else { return frame }
        var f = frame
        if snap {
            let margin = Self.edgeMargin
            let threshold: CGFloat = 36
            if abs(f.minX - area.minX) < threshold + margin { f.origin.x = area.minX + margin }
            if abs(area.maxX - f.maxX) < threshold + margin { f.origin.x = area.maxX - margin - f.width }
            if abs(f.minY - area.minY) < threshold + margin { f.origin.y = area.minY + margin }
            if abs(area.maxY - f.maxY) < threshold + margin { f.origin.y = area.maxY - margin - f.height }
        }
        f.origin.x = min(max(f.minX, area.minX), area.maxX - f.width)
        f.origin.y = min(max(f.minY, area.minY), area.maxY - f.height)
        return f
    }

    private func settle() {
        guard let panel, isVisible else { return }
        panel.setFrame(clamped(panel.frame, snap: false), display: true)
        pushGeometry()
    }

    private func saveOrigin() {
        guard let frame = panel?.frame else { return }
        Prefs.set(Keys.x, Double(frame.minX))
        Prefs.set(Keys.y, Double(frame.minY))
    }

    /// Kirim posisi bubble (koordinat Quartz) ke kamera supaya ditempel di tempat yang sama pada rekaman.
    private func pushGeometry() {
        guard isVisible, let panel else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        func quartz(_ r: NSRect) -> CGRect {
            CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
        }
        let screen = panel.screen ?? NSScreen.main
        BubbleCamera.shared.setGeometry(frame: quartz(panel.frame),
                                        screen: quartz(screen?.frame ?? .zero),
                                        shape: shape, mirrored: mirrored)
    }

    // MARK: Interaksi

    private func makePanel() -> BubblePanel {
        let panel = BubblePanel(contentRect: NSRect(x: 0, y: 0, width: side, height: side),
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        // isFloatingPanel sebelum level (lihat NotchController).
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false   // digeser manual, supaya posisi bisa diikuti rekaman secara langsung

        let view = BubbleContentView(session: BubbleCamera.shared.session)
        view.shape = shape
        view.mirrored = mirrored
        view.onMouseDown = { [weak self] in self?.beginDrag() }
        view.onMouseDragged = { [weak self] in self?.continueDrag() }
        view.onMouseUp = { [weak self] moved in self?.endDrag(moved: moved) }
        view.onResizeBegan = { [weak self] in self?.beginResize() }
        view.onResizeChanged = { [weak self] in self?.continueResize() }
        view.onResizeEnded = { [weak self] in self?.endResize() }
        view.onMagnify = { [weak self] amount in
            guard let self else { return }
            self.setSide(self.side * (1 + amount))
        }
        view.onClose = { [weak self] in self?.hide() }
        view.menuProvider = { [weak self] in self?.makeMenu() }
        panel.contentView = view
        content = view
        return panel
    }

    private func beginDrag() {
        guard let panel else { return }
        dragStart = (NSEvent.mouseLocation, panel.frame.origin)
    }

    private func continueDrag() {
        guard let panel, let start = dragStart else { return }
        let mouse = NSEvent.mouseLocation
        panel.setFrameOrigin(NSPoint(x: start.origin.x + mouse.x - start.mouse.x,
                                     y: start.origin.y + mouse.y - start.mouse.y))
        pushGeometry()
    }

    private func endDrag(moved: Bool) {
        dragStart = nil
        guard let panel else { return }
        if moved {
            let target = clamped(panel.frame, snap: true)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                panel.animator().setFrame(target, display: true)
            } completionHandler: {
                Task { @MainActor in self.pushGeometry() }
            }
            Prefs.set(Keys.x, Double(target.minX))
            Prefs.set(Keys.y, Double(target.minY))
        } else if content?.state == .denied,
                  let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        } else {
            shape = shape == .circle ? .rounded : .circle
        }
    }

    // Tarik tepinya: bubble membesar/mengecil dari tengah, mengikuti jarak kursor ke pusatnya.

    private func beginResize() {
        guard let panel else { return }
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        resizeStart = (center, side, shape.reach(from: center, to: NSEvent.mouseLocation))
    }

    private func continueResize() {
        guard let panel, let start = resizeStart else { return }
        let distance = shape.reach(from: start.center, to: NSEvent.mouseLocation)
        side = min(max(start.side + (distance - start.distance) * 2, Self.minSide), Self.maxSide)
        let frame = NSRect(x: start.center.x - side / 2, y: start.center.y - side / 2, width: side, height: side)
        panel.setFrame(clamped(frame, snap: false), display: true)
        pushGeometry()
    }

    private func endResize() {
        resizeStart = nil
        Prefs.set(Keys.side, Double(side))
        saveOrigin()
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()

        let sizeItem = NSMenuItem(title: L10n.bubbleSizeMenu, action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        for preset in BubbleSizePreset.allCases {
            let item = NSMenuItem(title: preset.title, action: #selector(menuSetSize(_:)), keyEquivalent: "")
            item.target = self
            item.tag = preset.rawValue
            item.state = abs(side - preset.side) < 1 ? .on : .off
            sizeMenu.addItem(item)
        }
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        let shapeItem = NSMenuItem(title: L10n.bubbleShapeMenu, action: nil, keyEquivalent: "")
        let shapeMenu = NSMenu()
        for (index, value) in BubbleShape.allCases.enumerated() {
            let title = value == .circle ? L10n.bubbleShapeCircle : L10n.bubbleShapeRounded
            let item = NSMenuItem(title: title, action: #selector(menuSetShape(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = value == shape ? .on : .off
            shapeMenu.addItem(item)
        }
        shapeItem.submenu = shapeMenu
        menu.addItem(shapeItem)

        let cameras = BubbleCamera.availableCameras()
        if cameras.count > 1 {
            let cameraItem = NSMenuItem(title: L10n.bubbleCameraMenu, action: nil, keyEquivalent: "")
            let cameraMenu = NSMenu()
            let selected = cameraID.flatMap { id in cameras.first { $0.uniqueID == id } }?.uniqueID
                ?? MirrorCamera.frontCamera()?.uniqueID
            for device in cameras {
                let item = NSMenuItem(title: device.localizedName, action: #selector(menuSetCamera(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = device.uniqueID
                item.state = device.uniqueID == selected ? .on : .off
                cameraMenu.addItem(item)
            }
            cameraItem.submenu = cameraMenu
            menu.addItem(cameraItem)
        }

        let mirrorItem = NSMenuItem(title: L10n.mirrorTitle, action: #selector(menuToggleMirror), keyEquivalent: "")
        mirrorItem.target = self
        mirrorItem.state = mirrored ? .on : .off
        menu.addItem(mirrorItem)

        menu.addItem(.separator())
        let close = NSMenuItem(title: L10n.bubbleClose, action: #selector(menuClose), keyEquivalent: "")
        close.target = self
        menu.addItem(close)
        return menu
    }

    @objc private func menuSetSize(_ item: NSMenuItem) { setSide(CGFloat(item.tag)) }
    @objc private func menuSetShape(_ item: NSMenuItem) { shape = BubbleShape.allCases[item.tag] }
    @objc private func menuSetCamera(_ item: NSMenuItem) { cameraID = item.representedObject as? String }
    @objc private func menuToggleMirror() { mirrored.toggle() }
    @objc private func menuClose() { hide() }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}

private final class BubblePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Isi bubble

/// Layer pratinjau sebagai satu-satunya isi view (layer-hosting), dipasang sebagai subview paling bawah.
private final class BubblePreviewHostView: NSView {
    let preview: AVCaptureVideoPreviewLayer

    init(session: AVCaptureSession) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        preview.videoGravity = .resizeAspectFill
        layer = preview
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Label yang tidak menangkap klik, supaya bubble tetap bisa digeser dari mana saja.
private final class BubbleLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class BubbleContentView: NSView {
    enum State { case loading, live, denied, noCamera }

    var onMouseDown: (() -> Void)?
    var onMouseDragged: (() -> Void)?
    var onMouseUp: ((_ moved: Bool) -> Void)?
    var onResizeBegan: (() -> Void)?
    var onResizeChanged: (() -> Void)?
    var onResizeEnded: (() -> Void)?
    var onMagnify: ((CGFloat) -> Void)?
    var onClose: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    var shape: BubbleShape = .circle { didSet { if shape != oldValue { morph() } } }
    var mirrored = true { didSet { applyMirroring() } }
    var state: State = .loading { didSet { applyState() } }

    private let host: BubblePreviewHostView
    private let label = BubbleLabel(wrappingLabelWithString: "")
    private let closeButton = NSButton()
    private var tracking: NSTrackingArea?
    private var downAt: NSPoint?
    private var moved = false
    private var resizing = false
    private var hoveringEdge = false
    private let handle = CALayer()
    private nonisolated(unsafe) var startObserver: NSObjectProtocol?

    init(session: AVCaptureSession) {
        host = BubblePreviewHostView(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
        layer?.masksToBounds = true
        addSubview(host)

        label.alignment = .center
        label.font = .systemFont(ofSize: 11)
        label.textColor = NSColor.white.withAlphaComponent(0.7)
        label.isSelectable = false
        addSubview(label)

        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L10n.bubbleClose)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .bold))
        closeButton.isBordered = false
        closeButton.contentTintColor = .white
        closeButton.wantsLayer = true
        closeButton.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        closeButton.layer?.cornerRadius = 11
        closeButton.alphaValue = 0
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.toolTip = L10n.bubbleClose
        addSubview(closeButton)

        // Titik kecil di kanan bawah: tanda bahwa ukurannya bisa ditarik.
        handle.backgroundColor = NSColor.white.cgColor
        handle.borderColor = NSColor.black.withAlphaComponent(0.35).cgColor
        handle.borderWidth = 1
        handle.cornerRadius = 7
        handle.opacity = 0
        handle.zPosition = 10
        layer?.addSublayer(handle)
        layer?.borderColor = NSColor.white.cgColor

        startObserver = NotificationCenter.default.addObserver(
            forName: .AVCaptureSessionDidStartRunning, object: session, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyMirroring() }
        }
        applyState()
    }

    deinit {
        if let startObserver { NotificationCenter.default.removeObserver(startObserver) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.frame = bounds
        let side = min(bounds.width, bounds.height)
        layer?.cornerRadius = cornerRadius
        // 45 derajat ke kanan bawah, tepat di dalam garis tepinya.
        let offset = shape == .circle ? (side / 2 - 13) * 0.7071 : side / 2 - 19
        handle.frame = CGRect(x: bounds.midX + offset - 7, y: bounds.midY - offset - 7, width: 14, height: 14)
        CATransaction.commit()
        let button: CGFloat = 22
        closeButton.frame = NSRect(x: (bounds.width - button) / 2, y: bounds.height - button - 12,
                                   width: button, height: button)
        label.frame = bounds.insetBy(dx: side * 0.16, dy: side * 0.3)
        applyMirroring()
        window?.invalidateShadow()
    }

    private var cornerRadius: CGFloat {
        let side = min(bounds.width, bounds.height)
        return shape == .circle ? side / 2 : side * BubbleShape.cornerFraction
    }

    /// Bulat <-> kotak dengan pegas, bukan loncat.
    private func morph() {
        guard let layer, bounds.width > 0 else { needsLayout = true; return }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let spring = CASpringAnimation(keyPath: "cornerRadius")
            spring.fromValue = layer.presentation()?.cornerRadius ?? layer.cornerRadius
            spring.toValue = cornerRadius
            spring.stiffness = 260
            spring.damping = 17
            spring.duration = spring.settlingDuration
            layer.add(spring, forKey: "morph")
            let pop = CASpringAnimation(keyPath: "sublayerTransform.scale")
            pop.fromValue = 1.09
            pop.toValue = 1
            pop.stiffness = 220
            pop.damping = 13
            pop.duration = pop.settlingDuration
            host.layer?.superlayer?.add(pop, forKey: "pop")
        }
        layer.cornerRadius = cornerRadius
        needsLayout = true
        // Bayangan jendela mengikuti bentuk yang sedang berubah.
        Task { @MainActor [weak self] in
            for _ in 0..<8 {
                try? await Task.sleep(nanoseconds: 70_000_000)
                self?.window?.invalidateShadow()
            }
        }
    }

    private func applyMirroring() {
        guard let connection = host.preview.connection, connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = mirrored
    }

    private func applyState() {
        host.isHidden = state != .live
        switch state {
        case .loading, .live: label.stringValue = ""
        case .denied: label.stringValue = L10n.bubblePermission
        case .noCamera: label.stringValue = L10n.mirrorNoCamera
        }
        label.isHidden = label.stringValue.isEmpty
    }

    @objc private func closeTapped() { onClose?() }

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        TipController.shared.cancel(owner: self)
        if shape.isEdge(convert(event.locationInWindow, from: nil), side: bounds.width) {
            resizing = true
            onResizeBegan?()
            return
        }
        downAt = NSEvent.mouseLocation
        moved = false
        onMouseDown?()
    }

    override func mouseDragged(with event: NSEvent) {
        if resizing {
            onResizeChanged?()
            return
        }
        guard let downAt else { return }
        let now = NSEvent.mouseLocation
        if !moved, hypot(now.x - downAt.x, now.y - downAt.y) < 3 { return }
        moved = true
        NSCursor.closedHand.set()
        onMouseDragged?()
    }

    override func mouseUp(with event: NSEvent) {
        if resizing {
            resizing = false
            onResizeEnded?()
            updateEdge(for: event)
            return
        }
        guard downAt != nil else { return }
        downAt = nil
        onMouseUp?(moved)
        updateEdge(for: event)
    }

    override func magnify(with event: NSEvent) {
        onMagnify?(event.magnification)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuProvider?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        setCloseVisible(true)
        handle.opacity = 1
        updateEdge(for: event)
        TipController.shared.schedule(L10n.bubbleTip, owner: self) { [weak self] in
            guard let self, let window = self.window else { return nil }
            // Tepi bawah saja, supaya tooltip-nya di bawah bubble dan tidak menutupi wajah.
            return NSRect(x: window.frame.minX, y: window.frame.minY, width: window.frame.width, height: 1)
        }
    }

    override func mouseMoved(with event: NSEvent) { updateEdge(for: event) }
    override func cursorUpdate(with event: NSEvent) { updateEdge(for: event) }

    override func mouseExited(with event: NSEvent) {
        TipController.shared.cancel(owner: self)
        guard !resizing else { return }
        setCloseVisible(false)
        handle.opacity = 0
        setEdge(false)
        NSCursor.arrow.set()
    }

    private func updateEdge(for event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let edge = shape.isEdge(point, side: bounds.width)
        setEdge(edge)
        guard edge else {
            (closeButton.frame.contains(point) ? NSCursor.pointingHand : NSCursor.openHand).set()
            return
        }
        let horizontal = abs(point.x - bounds.midX) > abs(point.y - bounds.midY)
        (horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).set()
    }

    private func setEdge(_ on: Bool) {
        guard hoveringEdge != on, let layer else { return }
        hoveringEdge = on
        let width: CGFloat = on ? 3 : 0
        let fade = CABasicAnimation(keyPath: "borderWidth")
        fade.fromValue = layer.presentation()?.borderWidth ?? layer.borderWidth
        fade.toValue = width
        fade.duration = 0.14
        layer.add(fade, forKey: "edge")
        layer.borderWidth = width
    }

    private func setCloseVisible(_ visible: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            closeButton.animator().alphaValue = visible ? 1 : 0
        }
    }
}

// MARK: - Tombol di notch

/// Tombol bulat untuk menyalakan/mematikan bubble kamera. `large` = ukuran baris kontrol saat merekam.
struct CameraBubbleToggle: View {
    @ObservedObject private var bubble = CameraBubbleController.shared
    var large = false

    var body: some View {
        Button { bubble.toggle() } label: {
            Image(systemName: "web.camera")
                .font(.system(size: large ? 13 : 11, weight: large ? .semibold : .medium))
                .foregroundColor(bubble.isVisible ? .black : .white)
                .frame(width: large ? 36 : 24, height: large ? 36 : 24)
                .background(Circle().fill(bubble.isVisible ? Color.white.opacity(0.9)
                                                           : Color.white.opacity(large ? 0.14 : 0.12)))
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: large ? Theme.hairlineWidth : 0))
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .animation(.easeOut(duration: 0.15), value: bubble.isVisible)
        .accessibilityLabel(L10n.bubbleTitle)
        .tip(L10n.bubbleHelp)
    }
}
