import AppKit
import AVFoundation
import SwiftUI

/// Kamera depan untuk fitur Cermin. Sesi baru dibuat saat Cermin pertama kali dibuka,
/// dan kamera hanya menyala selama panel Cermin tampil.
final class MirrorCamera: @unchecked Sendable {
    static let shared = MirrorCamera()

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "memoir.mirror.camera")
    private var configured = false
    private var hasInput = false

    /// Menyalakan kamera; `ready(true)` di main queue bila kamera siap, `ready(false)` bila tidak ada kamera.
    func start(ready: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            if !configured {
                configured = true
                session.beginConfiguration()
                session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .medium
                if let device = Self.frontCamera(),
                   let input = try? AVCaptureDeviceInput(device: device),
                   session.canAddInput(input) {
                    session.addInput(input)
                    hasInput = true
                }
                session.commitConfiguration()
            }
            if hasInput, !session.isRunning { session.startRunning() }
            let ok = hasInput
            DispatchQueue.main.async { ready(ok) }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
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

    init(session: AVCaptureSession) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.black.cgColor
        preview.videoGravity = .resizeAspectFill
        layer?.addSublayer(preview)
        applyMirroring()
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
    @State private var ready = false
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
                if status == .authorized, ready {
                    MirrorPreview(session: MirrorCamera.shared.session)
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
            .animation(.easeOut(duration: 0.25), value: ready)
        }
        .onAppear { startIfAllowed() }
        .onDisappear {
            ready = false
            MirrorCamera.shared.stop()
        }
    }

    private func startIfAllowed() {
        status = AVCaptureDevice.authorizationStatus(for: .video)
        guard status == .authorized else { return }
        MirrorCamera.shared.start { ok in
            Task { @MainActor in
                noCamera = !ok
                ready = ok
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
