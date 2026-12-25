import AppKit
import AVFoundation
import SwiftUI

/// Kamera depan untuk fitur Cermin. Sesi dikonfigurasi sekali dan dijaga token generasi agar
/// penutupan panel lama tidak menghentikan pembukaan baru, serta layer preview selalu terpasang
/// sebelum `startRunning()` dipanggil.
final class MirrorCamera: @unchecked Sendable {
    static let shared = MirrorCamera()

    final class SessionBox: @unchecked Sendable {
        let session: AVCaptureSession
        init(_ session: AVCaptureSession) { self.session = session }
    }

    private let queue = DispatchQueue(label: "memoir.mirror.camera")
    private let lock = NSLock()
    private let session = AVCaptureSession()
    private var currentToken: Int = 0

    /// Pesan token sesi baru untuk pembukaan panel Cermin saat ini.
    func issueToken() -> Int {
        lock.lock(); defer { lock.unlock() }
        currentToken += 1
        return currentToken
    }

    /// Siapkan input kamera untuk `token` tanpa memanggil `startRunning()` dulu, agar
    /// `AVCaptureVideoPreviewLayer` terpasang lebih dulu sebelum aliran video dimulai.
    func prepare(token: Int, ready: @escaping @Sendable (SessionBox?) -> Void) {
        queue.async { [self] in
            guard isTokenCurrent(token) else { return }
            if session.isRunning { session.stopRunning() }
            guard isTokenCurrent(token) else { return }

            // Kamera pilihan sama dengan bubble; kembali ke kamera bawaan bila sudah tidak terhubung.
            let wanted = Prefs.string("memoir.bubble.camera").flatMap { AVCaptureDevice(uniqueID: $0) } ?? Self.frontCamera()
            let hasConnectedInput = session.inputs.contains {
                guard let device = ($0 as? AVCaptureDeviceInput)?.device else { return false }
                return device.isConnected && device.uniqueID == wanted?.uniqueID
            }
            if !hasConnectedInput {
                session.beginConfiguration()
                session.inputs.forEach { session.removeInput($0) }
                session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .medium
                if let device = wanted,
                   let input = try? AVCaptureDeviceInput(device: device),
                   session.canAddInput(input) {
                    session.addInput(input)
                }
                session.commitConfiguration()
            }

            let box = session.inputs.isEmpty ? nil : SessionBox(session)
            DispatchQueue.main.async {
                if self.isTokenCurrent(token) { ready(box) }
            }
        }
    }

    /// Mulai menjalankan kamera setelah `AVCaptureVideoPreviewLayer` sudah terpasang.
    func beginRunning(token: Int) {
        queue.async { [self] in
            guard isTokenCurrent(token), !session.inputs.isEmpty else { return }
            if !session.isRunning { session.startRunning() }
            if !isTokenCurrent(token), session.isRunning {
                session.stopRunning()
            }
        }
    }

    /// Hentikan sesi jika token masih sama dengan panel yang menutup (mencegah race saat buka cepat).
    func stop(token: Int) {
        lock.lock()
        guard currentToken == token else { lock.unlock(); return }
        currentToken += 1
        lock.unlock()
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    /// Hentikan kamera segera saat state `showingMirror` dimatikan.
    func stopNow() {
        lock.lock()
        currentToken += 1
        lock.unlock()
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func isTokenCurrent(_ token: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return currentToken == token
    }

    /// Kamera bawaan (FaceTime HD) dulu, lalu kamera lain yang tersedia.
    static func frontCamera() -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
            ?? AVCaptureDevice.default(for: .video)
    }
}

/// Layer pratinjau kamera, dibalik horizontal seperti cermin.
private final class MirrorPreviewNSView: NSView {
    private let preview: AVCaptureVideoPreviewLayer
    private nonisolated(unsafe) var startObserver: NSObjectProtocol?

    init(session: AVCaptureSession) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        // Assign layer sebelum wantsLayer = true sesuai kontrak layer-hosting NSView AppKit.
        let root = CALayer()
        root.backgroundColor = NSColor.clear.cgColor
        self.layer = root
        self.wantsLayer = true
        preview.videoGravity = .resizeAspectFill
        root.addSublayer(preview)
        startObserver = NotificationCenter.default.addObserver(
            forName: .AVCaptureSessionDidStartRunning,
            object: session,
            queue: .main
        ) { [weak self] _ in
            self?.applyMirroring()
        }
        applyMirroring()
    }

    deinit {
        if let startObserver { NotificationCenter.default.removeObserver(startObserver) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = bounds
        CATransaction.commit()
        applyMirroring()
    }

    private func applyMirroring() {
        guard let connection = preview.connection else { return }
        if !connection.isEnabled { connection.isEnabled = true }
        guard connection.isVideoMirroringSupported else { return }
        if connection.automaticallyAdjustsVideoMirroring { connection.automaticallyAdjustsVideoMirroring = false }
        if !connection.isVideoMirrored { connection.isVideoMirrored = true }
    }
}

private struct MirrorPreview: NSViewRepresentable {
    let session: AVCaptureSession
    let onAttach: () -> Void
    func makeNSView(context: Context) -> NSView {
        let view = MirrorPreviewNSView(session: session)
        onAttach()
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Halaman Kamera: cermin untuk cek penampilan di kiri, bubble kamera di kanan.
struct MirrorPanel: View {
    @ObservedObject var model: RecorderModel
    @ObservedObject private var bubble = CameraBubbleController.shared
    @State private var cameras: [AVCaptureDevice] = []
    @State private var status = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var sessionBox: MirrorCamera.SessionBox?
    @State private var sessionToken = 0
    @State private var noCamera = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Color.white.opacity(0.085)
                if status == .authorized, let box = sessionBox {
                    MirrorPreview(session: box.session) {
                        MirrorCamera.shared.beginRunning(token: sessionToken)
                    }
                    .id(sessionToken)
                    .transition(.opacity)
                } else if status == .authorized {
                    if noCamera {
                        message(L10n.mirrorNoCamera)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } else if status == .notDetermined {
                    VStack(spacing: 10) {
                        message(L10n.mirrorPermissionPrompt)
                        pillButton(L10n.enableButton) { requestAccess() }
                    }
                } else {
                    VStack(spacing: 10) {
                        message(L10n.mirrorPermissionDenied)
                        pillButton(L10n.openSettingsButton) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
            .frame(width: 312, height: 232)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .animation(.easeOut(duration: 0.25), value: sessionBox != nil)

            VStack(spacing: 8) {
                cameraMenu
                bubbleCard
                CapsuleSegment(options: BubbleShape.allCases, selection: $bubble.shape) {
                    $0 == .circle ? L10n.bubbleShapeCircle : L10n.bubbleShapeRounded
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 232)
        }
        .onAppear {
            cameras = BubbleCamera.availableCameras()
            startIfAllowed()
        }
        .onChange(of: model.showingMirror) { _, showing in
            if !showing { sessionBox = nil }
        }
        .onDisappear {
            sessionBox = nil
            MirrorCamera.shared.stop(token: sessionToken)
        }
    }

    private var cameraName: String {
        cameras.first { $0.uniqueID == bubble.cameraID }?.localizedName
            ?? MirrorCamera.frontCamera()?.localizedName ?? L10n.mirrorNoCamera
    }

    /// Satu pilihan kamera untuk cermin dan bubble.
    private var cameraMenu: some View {
        Menu {
            ForEach(cameras, id: \.uniqueID) { camera in
                Button(camera.localizedName) {
                    bubble.cameraID = camera.uniqueID
                    startIfAllowed()
                }
            }
        } label: {
            Text(cameraName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .padding(.leading, 16).padding(.trailing, 36)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 48)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.085)))
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .hoverCursor(.pointer)
        .overlay(alignment: .trailing) {
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.white.opacity(0.8))
                .padding(.trailing, 16)
                .allowsHitTesting(false)
        }
        .tip(L10n.bubbleCameraMenu)
    }

    private var bubbleCard: some View {
        Button { bubble.toggle() } label: {
            VStack(alignment: .leading, spacing: 1) {
                Image(systemName: "web.camera").font(.system(size: 18, weight: .medium))
                Spacer(minLength: 8)
                Text(L10n.bubbleTitle).font(.system(size: 13, weight: .semibold))
                Text(bubble.isVisible ? L10n.bubbleOnHint : L10n.bubbleOffHint)
                    .font(.system(size: 11))
                    .opacity(0.7)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(15)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .choiceCard(selected: bubble.isVisible, radius: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .accessibilityAddTraits(bubble.isVisible ? .isSelected : [])
        .tip(L10n.bubbleHelp)
    }

    private func startIfAllowed() {
        status = AVCaptureDevice.authorizationStatus(for: .video)
        guard status == .authorized else { return }
        let token = MirrorCamera.shared.issueToken()
        sessionToken = token
        sessionBox = nil
        noCamera = false
        MirrorCamera.shared.prepare(token: token) { box in
            Task { @MainActor in
                guard sessionToken == token else { return }
                noCamera = (box == nil)
                sessionBox = box
            }
        }
    }

    private func requestAccess() {
        AVCaptureDevice.requestAccess(for: .video) { _ in
            Task { @MainActor in startIfAllowed() }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(.white.opacity(0.6))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
    }

    private func pillButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.14)))
                .contentShape(Capsule())
        }
        .buttonStyle(.notch)
    }
}
