import AppKit
import ApplicationServices
import AVFoundation
import SwiftUI

/// Mengelola jendela Setup Assistant interaktif (izin macOS + pasang ekstensi Chrome).
@MainActor
final class SetupWizardController: NSObject, NSWindowDelegate {
    static let completedKey = "memoir.setupCompleted"
    static let extensionDirKey = "memoir.extensionDir"

    private let model: RecorderModel
    private var window: NSWindow?

    init(model: RecorderModel) {
        self.model = model
        super.init()
    }

    func show() {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 460),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.setupWindowTitle
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(red: 0.047, green: 0.047, blue: 0.055, alpha: 1)
        win.level = .floating
        win.delegate = self
        win.contentView = NSHostingView(
            rootView: SetupWizardView(
                model: model,
                windowProvider: { [weak self] in self?.window },
                onFinish: { [weak self] in self?.finish() }
            )
        )
        win.center()
        self.window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func finish() {
        Prefs.set(Self.completedKey, true)
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        Prefs.set(Self.completedKey, true)
        window?.contentView = nil
        window = nil
    }
}

private struct SetupWizardView: View {
    private enum Step: Int, CaseIterable {
        case permissions = 1
        case folder = 2
        case loadExtension = 3
    }

    @ObservedObject var model: RecorderModel
    let windowProvider: () -> NSWindow?
    let onFinish: () -> Void

    @State private var step: Step = .permissions
    @State private var screenGranted = CGPreflightScreenCaptureAccess()
    @State private var micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)

    @State private var extensionTargetURL = Self.initialExtensionDir()
    @State private var copyError: String?
    @State private var copiedChromeURL = false
    @State private var copiedFolderPath = false
    @State private var connectedBrowsers: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Group {
                switch step {
                case .permissions: permissionsStep
                case .folder: folderStep
                case .loadExtension: loadExtensionStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .padding(.horizontal, 22)
        .padding(.top, 36)
        .padding(.bottom, 20)
        .frame(width: 540, height: 460)
        .foregroundColor(.white)
        .task(id: step) {
            while !Task.isCancelled {
                refreshLiveState()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 38, height: 38)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(stepTitle)
                    .font(.system(size: 16, weight: .semibold))
                Text(stepSubtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(L10n.setupStepBadge(step.rawValue, Step.allCases.count))
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.white.opacity(0.65))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .hairline(Capsule())
        }
    }

    private var stepTitle: String {
        switch step {
        case .permissions: return L10n.setupPermTitle
        case .folder: return L10n.setupFolderTitle
        case .loadExtension: return L10n.setupLoadTitle
        }
    }

    private var stepSubtitle: String {
        switch step {
        case .permissions: return L10n.setupPermSubtitle
        case .folder: return L10n.setupFolderSubtitle
        case .loadExtension: return L10n.setupLoadSubtitle
        }
    }

    // MARK: - Step 1: Izin macOS

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            permissionRow(
                icon: "display",
                title: L10n.setupPermScreenTitle,
                detail: L10n.setupPermScreenDesc,
                granted: screenGranted,
                buttonTitle: L10n.setupPermAllow,
                secondarySettings: { openPrivacy("Privacy_ScreenCapture") }
            ) {
                _ = CGRequestScreenCaptureAccess()
                openPrivacy("Privacy_ScreenCapture")
            }

            permissionRow(
                icon: "mic.fill",
                title: L10n.setupPermMicTitle,
                detail: L10n.setupPermMicDesc,
                granted: micStatus == .authorized,
                buttonTitle: micStatus == .notDetermined ? L10n.setupPermAllow : L10n.setupPermOpenSettings
            ) {
                if micStatus == .notDetermined {
                    Task {
                        _ = await AVCaptureDevice.requestAccess(for: .audio)
                        refreshLiveState()
                    }
                } else {
                    model.openMicPrivacySettings()
                }
            }

            permissionRow(
                icon: "camera.fill",
                title: L10n.setupPermCameraTitle,
                detail: L10n.setupPermCameraDesc,
                granted: cameraStatus == .authorized,
                buttonTitle: cameraStatus == .notDetermined ? L10n.setupPermAllow : L10n.setupPermOpenSettings
            ) {
                if cameraStatus == .notDetermined {
                    Task {
                        _ = await AVCaptureDevice.requestAccess(for: .video)
                        refreshLiveState()
                    }
                } else {
                    openPrivacy("Privacy_Camera")
                }
            }

            if !screenGranted {
                Text(L10n.setupPermRestartHint)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.45))
                    .padding(.top, 2)
            }
        }
    }

    private func permissionRow(
        icon: String,
        title: String,
        detail: String,
        granted: Bool,
        buttonTitle: String,
        secondarySettings: (() -> Void)? = nil,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundColor(granted ? .green : .white.opacity(0.8))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.08)))

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if granted {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                    Text(L10n.setupPermGranted)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.green)
            } else {
                HStack(spacing: 6) {
                    if let secondarySettings {
                        secondaryButton(L10n.setupPermOpenSettings, action: secondarySettings)
                    }
                    secondaryButton(buttonTitle, action: action)
                }
            }
        }
        .padding(12)
        .surface(9)
    }

    // MARK: - Step 2: Salin Folder Ekstensi

    private var folderStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.setupFolderLocationLabel.uppercased())
                    .sectionHeaderStyle()

                HStack(spacing: 8) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.8))
                    Text(RecorderModel.displayPath(extensionTargetURL.path))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.white.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    secondaryButton(L10n.setupFolderChange, icon: "folder", action: chooseFolder)
                }
                .padding(11)
                .surface(9)
            }

            if let copyError {
                Text(copyError)
                    .font(.system(size: 11))
                    .foregroundColor(.red.opacity(0.95))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.45))
                    .padding(.top, 1)
                Text(L10n.setupFolderSkipNote)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(9, fill: 0.03)
        }
    }

    // MARK: - Step 3: Load Unpacked & Status Live

    private var loadExtensionStep: some View {
        VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 7) {
                stepNumberRow(1, text: L10n.setupLoadStep1)
                stepNumberRow(2, text: L10n.setupLoadStep2)
                stepNumberRow(3, text: L10n.setupLoadStep3)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(9)

            HStack(spacing: 8) {
                secondaryButton(
                    copiedChromeURL ? L10n.setupCopiedChromeURL : L10n.setupCopyOpenChrome,
                    icon: copiedChromeURL ? "checkmark" : "safari",
                    action: copyChromeURLAndOpenBrowser
                )
                secondaryButton(
                    copiedFolderPath ? L10n.setupCopiedPath : L10n.setupCopyPath,
                    icon: copiedFolderPath ? "checkmark" : "doc.on.doc",
                    action: copyFolderPath
                )
                secondaryButton(L10n.setupShowInFinder, icon: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([extensionTargetURL])
                }
            }

            HStack(spacing: 10) {
                let connected = !connectedBrowsers.isEmpty
                Circle()
                    .fill(connected ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text(connected
                     ? L10n.setupBridgeConnected(connectedBrowsers.joined(separator: ", "))
                     : L10n.setupBridgeWaiting)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(connected ? .green : .white.opacity(0.75))
                Spacer(minLength: 6)
                if !connected {
                    secondaryButton(L10n.setupRecheckBridge, icon: "arrow.clockwise") {
                        model.reconnectBridge()
                        refreshLiveState()
                    }
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(9)

            if connectedBrowsers.isEmpty {
                Text(L10n.setupLoadSkipNote)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.45))
            }
        }
    }

    private func stepNumberRow(_ number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(number)")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.black)
                .frame(width: 17, height: 17)
                .background(Circle().fill(Color.white.opacity(0.88)))
            Text(text)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Footer Navigation

    private var footer: some View {
        HStack {
            if step != .permissions {
                secondaryButton(L10n.setupBack) {
                    step = Step(rawValue: step.rawValue - 1) ?? .permissions
                }
            }
            Spacer()
            switch step {
            case .permissions:
                primaryButton(L10n.setupNext) {
                    step = .folder
                }
            case .folder:
                secondaryButton(L10n.setupFolderSkip, action: onFinish)
                primaryButton(L10n.setupFolderInstallNext, action: installExtensionFolderAndContinue)
            case .loadExtension:
                if connectedBrowsers.isEmpty {
                    secondaryButton(L10n.setupSkip, action: onFinish)
                }
                primaryButton(L10n.setupDone, action: onFinish)
            }
        }
    }

    // MARK: - Button Helpers

    private func secondaryButton(_ title: String, icon: String? = nil, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                }
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(shape.fill(Color.white.opacity(0.11)))
            .hairline(shape)
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.black)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(shape.fill(Color.white))
                .sheen(shape)
                .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
    }

    // MARK: - Actions & Helpers

    private func refreshLiveState() {
        screenGranted = CGPreflightScreenCaptureAccess()
        micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        var seen: Set<String> = []
        connectedBrowsers = model.bridge.connectionSummary
            .map { Browsers.displayName(for: $0.bundleID) }
            .filter { seen.insert($0).inserted }
    }

    private func openPrivacy(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = extensionTargetURL.deletingLastPathComponent()
        panel.prompt = L10n.setupFolderPickerPrompt

        let applyURL: (URL) -> Void = { chosen in
            let target = chosen.lastPathComponent == "ChromeExtension"
                ? chosen
                : chosen.appendingPathComponent("ChromeExtension", isDirectory: true)
            extensionTargetURL = target
            Prefs.set(SetupWizardController.extensionDirKey, target.path)
            copyError = nil
        }

        if let host = windowProvider() {
            panel.beginSheetModal(for: host) { response in
                if response == .OK, let url = panel.url { applyURL(url) }
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            applyURL(url)
        }
    }

    private func installExtensionFolderAndContinue() {
        guard let source = Self.bundledExtensionURL() else {
            copyError = L10n.setupFolderMissingSource
            return
        }
        let fm = FileManager.default
        let target = extensionTargetURL
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path), target.lastPathComponent == "ChromeExtension" {
                try fm.removeItem(at: target)
            }
            try fm.copyItem(at: source, to: target)
            Prefs.set(SetupWizardController.extensionDirKey, target.path)
            copyError = nil
            model.reconnectBridge()
            step = .loadExtension
        } catch {
            copyError = L10n.setupFolderCopyFailed(error.localizedDescription)
        }
    }

    private func copyChromeURLAndOpenBrowser() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("chrome://extensions", forType: .string)
        copiedChromeURL = true
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            copiedChromeURL = false
        }

        if let appURL = Browsers.chromiumBundleIDs.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func copyFolderPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(extensionTargetURL.path, forType: .string)
        copiedFolderPath = true
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            copiedFolderPath = false
        }
    }

    private static func initialExtensionDir() -> URL {
        if let saved = Prefs.string(SetupWizardController.extensionDirKey), !saved.isEmpty {
            return URL(fileURLWithPath: saved, isDirectory: true)
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true)
        return docs.appendingPathComponent("Memoir/ChromeExtension", isDirectory: true)
    }

    private static func bundledExtensionURL() -> URL? {
        let fm = FileManager.default
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("ChromeExtension", isDirectory: true),
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("ChromeExtension", isDirectory: true),
        ].compactMap { $0 }
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }
    }
}
