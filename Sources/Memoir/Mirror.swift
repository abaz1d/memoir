import AppKit
import AVFoundation
import SwiftUI

/// Kamera depan untuk fitur Cermin. Tiap kali Cermin dibuka, dibuat `AVCaptureSession` baru dengan
/// token generasi agar penutupan panel lama tidak mematikan sesi baru dan preview tidak pernah hitam.
final class MirrorCamera: @unchecked Sendable {
    static let shared = MirrorCamera()

    final class SessionBox: @unchecked Sendable {
        let session: AVCaptureSession
        init(_ session: AVCaptureSession) { self.session = session }
    }

    private let queue = DispatchQueue(label: "memoir.mirror.camera")
    private let lock = NSLock()
    private var session: AVCaptureSession?
    private var currentToken: Int = 0

    /// Pesan token sesi baru untuk pembukaan panel Cermin saat ini.
    func issueToken() -> Int {
        lock.lock(); defer { lock.unlock() }
        currentToken += 1
        return currentToken
    }

    /// Menyalakan kamera dengan `AVCaptureSession` baru; memanggil `ready(box)` di main queue.
    func start(token: Int, ready: @escaping @Sendable (SessionBox?) -> Void) {
        queue.async { [self] in
            tearDownSession()
            guard isTokenCurrent(token) else { return }

            let next = AVCaptureSession()
            next.beginConfiguration()
            next.sessionPreset = next.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .medium
            var hasInput = false
            if let device = Self.frontCamera(),
               let input = try? AVCaptureDeviceInput(device: device),
               next.canAddInput(input) {
                next.addInput(input)
                hasInput = true
            }
            next.commitConfiguration()

            guard hasInput, isTokenCurrent(token) else {
                next.inputs.forEach { next.removeInput($0) }
                DispatchQueue.main.async {
                    if self.isTokenCurrent(token) { ready(nil) }
                }
                return
            }

            next.startRunning()
            guard isTokenCurrent(token) else {
                next.stopRunning()
                next.inputs.forEach { next.removeInput($0) }
                return
            }
            self.session = next
            let box = SessionBox(next)
            DispatchQueue.main.async {
                if self.isTokenCurrent(token) { ready(box) }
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
            tearDownSession()
        }
    }

    /// Hentikan kamera segera saat state `showingMirror` dimatikan.
    func stopNow() {
        lock.lock()
        currentToken += 1
        lock.unlock()
        queue.async { [self] in
            tearDownSession()
        }
    }

    private func isTokenCurrent(_ token: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return currentToken == token
    }

    private func tearDownSession() {
        guard let existing = session else { return }
        session = nil
        if existing.isRunning { existing.stopRunning() }
        existing.inputs.forEach { existing.removeInput($0) }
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
        root.backgroundColor = NSColor.black.cgColor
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
        guard let connection = preview.connection, connection.isVideoMirroringSupported else { return }
        if connection.automaticallyAdjustsVideoMirroring { connection.automaticallyAdjustsVideoMirroring = false }
        if !connection.isVideoMirrored { connection.isVideoMirrored = true }
    }
}

private struct MirrorPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> NSView { MirrorPreviewNSView(session: session) }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Panel Cermin di notch: pratinjau kamera depan untuk cek penampilan sebelum meeting.
struct MirrorPanel: View {
    @ObservedObject var model: RecorderModel
    @State private var status = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var sessionBox: MirrorCamera.SessionBox?
    @State private var sessionToken = 0
    @State private var noCamera = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                PanelBackButton { model.showingMirror = false }
                Text(L10n.mirrorTitle).font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 0)
            }
            .frame(height: 24)

            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05))
                if status == .authorized, let box = sessionBox {
                    MirrorPreview(session: box.session)
                        .id(sessionToken)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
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
            .frame(height: 300)
            .animation(.easeOut(duration: 0.25), value: sessionBox != nil)
        }
        .onAppear { startIfAllowed() }
        .onDisappear {
            sessionBox = nil
            MirrorCamera.shared.stop(token: sessionToken)
        }
    }

    private func startIfAllowed() {
        status = AVCaptureDevice.authorizationStatus(for: .video)
        guard status == .authorized else { return }
        let token = MirrorCamera.shared.issueToken()
        sessionToken = token
        sessionBox = nil
        noCamera = false
        MirrorCamera.shared.start(token: token) { box in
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

/// Tombol kembali kecil di kiri judul panel (Rekaman, Pengaturan, Cermin).
struct PanelBackButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.8))
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .accessibilityLabel(L10n.backTitle)
        .help(L10n.backTitle)
    }
}
