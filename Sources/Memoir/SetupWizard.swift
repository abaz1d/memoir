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
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 604),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.setupWindowTitle
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.animationBehavior = .documentWindow
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(white: 0.1, alpha: 1)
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
        win.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func finish() {
        Prefs.set(Self.completedKey, true)
        window?.close()
        // Tunjukkan tempat Memoir tinggal.
        if !model.expanded { model.onToggleNotch?() }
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

    /// Notch turun saat jendela dibuka.
    @State private var arrived = false
    @State private var forward = true
    /// Senang sebentar tiap ada yang berhasil.
    @State private var cheering = false
    @State private var doubting = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            stage
            VStack(spacing: 0) {
                VStack(spacing: 5) {
                    Text(stepTitle).font(.system(size: 21, weight: .bold))
                    Text(stepSubtitle)
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.68))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 440)
                }
                .padding(.top, 18).padding(.bottom, 18)
                switch step {
                case .permissions: permissionsStep
                case .folder: folderStep
                case .loadExtension: loadExtensionStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .id(step)
            .transition(.asymmetric(
                insertion: .modifier(active: StepShift(x: reduceMotion ? 0 : (forward ? 46 : -46), amount: 1),
                                     identity: StepShift(x: 0, amount: 0)),
                removal: .opacity.animation(.easeOut(duration: 0.1))))
            footer
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 22)
        .frame(width: 600, height: 604)
        .foregroundColor(.white)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .focusEffectDisabled()
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.68).delay(0.15)) { arrived = true }
        }
        .onChange(of: successCount) { old, new in
            if new > old { cheer() }
        }
        .task(id: step) {
            while !Task.isCancelled {
                refreshLiveState()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    // MARK: - Panggung: notch yang menemani

    private var stage: some View {
        ZStack(alignment: .top) {
            SetupGlow()
                .frame(width: 330, height: 120)
                .offset(y: 26)
                .opacity(arrived ? 1 : 0)
            NotchShape(topRadius: 16, bottomRadius: arrived ? 34 : 10)
                .fill(Color.black)
                .frame(width: arrived ? 244 : 150, height: arrived ? 112 : 0)
            if arrived {
                NotchFaceView(mood: mood, asleep: false)
                    .frame(width: 150, height: 66)
                    .padding(.top, 27)
                    .animation(.spring(response: 0.34, dampingFraction: 0.62), value: mood)
                    .transition(.opacity.combined(with: .scale(scale: 0.7, anchor: .top)))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 118, alignment: .top)
    }

    private var mood: NotchMood {
        if copyError != nil && step == .folder { return .worried }
        if cheering { return .happy }
        if doubting { return .worried }
        switch step {
        case .permissions: return grantedCount == 3 ? .happy : .calm
        case .folder: return .calm
        case .loadExtension: return connectedBrowsers.isEmpty ? .calm : .happy
        }
    }

    private var grantedCount: Int {
        [screenGranted, micStatus == .authorized, cameraStatus == .authorized].filter { $0 }.count
    }

    private var successCount: Int { grantedCount + (connectedBrowsers.isEmpty ? 0 : 1) }

    private func cheer() {
        cheering = true
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            cheering = false
        }
    }

    private func go(to next: Step) {
        forward = next.rawValue > step.rawValue
        doubting = false
        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { step = next }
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

    // MARK: - Langkah 1: izin macOS

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsGroup {
                permissionRow(icon: "display", title: L10n.setupPermScreenTitle, detail: L10n.setupPermScreenDesc,
                              granted: screenGranted, buttonTitle: L10n.setupPermAllow) {
                    _ = CGRequestScreenCaptureAccess()
                    openPrivacy("Privacy_ScreenCapture")
                }
                SettingsLine()
                permissionRow(icon: "mic", title: L10n.setupPermMicTitle, detail: L10n.setupPermMicDesc,
                              granted: micStatus == .authorized,
                              buttonTitle: micStatus == .notDetermined ? L10n.setupPermAllow : L10n.setupPermOpenSettings) {
                    if micStatus == .notDetermined {
                        Task {
                            _ = await AVCaptureDevice.requestAccess(for: .audio)
                            refreshLiveState()
                        }
                    } else {
                        model.openMicPrivacySettings()
                    }
                }
                SettingsLine()
                permissionRow(icon: "camera", title: L10n.setupPermCameraTitle, detail: L10n.setupPermCameraDesc,
                              granted: cameraStatus == .authorized,
                              buttonTitle: cameraStatus == .notDetermined ? L10n.setupPermAllow : L10n.setupPermOpenSettings) {
                    if cameraStatus == .notDetermined {
                        Task {
                            _ = await AVCaptureDevice.requestAccess(for: .video)
                            refreshLiveState()
                        }
                    } else {
                        openPrivacy("Privacy_Camera")
                    }
                }
            }
            if !screenGranted { note(L10n.setupPermRestartHint) }
        }
    }

    private func permissionRow(icon: String, title: String, detail: String, granted: Bool, buttonTitle: String,
                               action: @escaping () -> Void) -> some View {
        SettingRow(icon: icon, title: title, detail: detail) {
            ZStack(alignment: .trailing) {
                if granted {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.black)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white))
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                        .accessibilityLabel(L10n.setupPermGranted)
                } else {
                    PanelPill(title: buttonTitle, height: 32, action: action)
                        .transition(.opacity)
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.55), value: granted)
        }
    }

    // MARK: - Langkah 2: salin folder ekstensi

    private var folderStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsGroup {
                SettingRow(icon: "folder", title: L10n.setupFolderLocationLabel,
                           detail: RecorderModel.displayPath(extensionTargetURL.path)) {
                    PanelPill(title: L10n.setupFolderChange, height: 32, action: chooseFolder)
                }
            }
            if let copyError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12))
                    Text(copyError).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundColor(Color(red: 1, green: 0.55, blue: 0.52))
                .padding(.horizontal, 6)
                .transition(.opacity)
            }
            note(L10n.setupFolderSkipNote)
        }
        .animation(.easeOut(duration: 0.18), value: copyError)
    }

    // MARK: - Langkah 3: muat ekstensi & status langsung

    private var loadExtensionStep: some View {
        let connected = !connectedBrowsers.isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            SettingsGroup {
                VStack(alignment: .leading, spacing: 12) {
                    instruction(1, L10n.setupLoadStep1)
                    instruction(2, L10n.setupLoadStep2)
                    instruction(3, L10n.setupLoadStep3)
                    HStack(spacing: 7) {
                        PanelPill(title: copiedChromeURL ? L10n.setupCopiedChromeURL : L10n.setupCopyOpenChrome,
                                  icon: copiedChromeURL ? "checkmark" : "safari", on: copiedChromeURL, height: 32,
                                  action: copyChromeURLAndOpenBrowser)
                        PanelPill(title: copiedFolderPath ? L10n.setupCopiedPath : L10n.setupCopyPath,
                                  icon: copiedFolderPath ? "checkmark" : "doc.on.doc", on: copiedFolderPath, height: 32,
                                  action: copyFolderPath)
                        RoundIconButton(icon: "folder", label: L10n.setupShowInFinder, size: 32) {
                            NSWorkspace.shared.activateFileViewerSelecting([extensionTargetURL])
                        }
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
            }
            HStack(spacing: 11) {
                ZStack {
                    if connected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.black)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.white))
                            .transition(.scale(scale: 0.2).combined(with: .opacity))
                    } else {
                        ProgressView().controlSize(.small).transition(.opacity)
                    }
                }
                .frame(width: 24, height: 24)
                Text(connected ? L10n.setupBridgeConnected(connectedBrowsers.joined(separator: ", ")) : L10n.setupBridgeWaiting)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if !connected {
                    PanelPill(title: L10n.setupRecheckBridge, height: 32) {
                        model.reconnectBridge()
                        refreshLiveState()
                    }
                }
            }
            .padding(.horizontal, 15)
            .frame(minHeight: 52)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(connected ? 0.13 : 0.06)))
            .animation(.spring(response: 0.4, dampingFraction: 0.6), value: connected)
            if !connected { note(L10n.setupLoadSkipNote) }
        }
    }

    private func instruction(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Text("\(number)")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.black)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.white.opacity(0.92)))
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(.white.opacity(0.62))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
    }

    // MARK: - Navigasi

    private var footer: some View {
        HStack(spacing: 8) {
            if step != .permissions {
                RoundIconButton(icon: "chevron.left", label: L10n.setupBack, size: 38) {
                    go(to: Step(rawValue: step.rawValue - 1) ?? .permissions)
                }
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { item in
                    Capsule()
                        .fill(Color.white.opacity(item.rawValue <= step.rawValue ? 0.95 : 0.2))
                        .frame(width: item == step ? 26 : 8, height: 8)
                }
            }
            .padding(.leading, 4)
            .accessibilityElement()
            .accessibilityLabel(L10n.setupStepBadge(step.rawValue, Step.allCases.count))
            Spacer()
            switch step {
            case .permissions:
                PanelPill(title: L10n.setupNext, on: true, height: 38) { go(to: .folder) }
            case .folder:
                skipButton(L10n.setupFolderSkip)
                PanelPill(title: L10n.setupFolderInstallNext, on: true, height: 38, action: installExtensionFolderAndContinue)
            case .loadExtension:
                if connectedBrowsers.isEmpty { skipButton(L10n.setupSkip) }
                PanelPill(title: L10n.setupDone, on: true, height: 38, action: onFinish)
            }
        }
        .frame(height: 38)
    }

    private func skipButton(_ title: String) -> some View {
        PanelPill(title: title, height: 38, action: onFinish)
            .onHover { doubting = $0 }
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
            cheer()
            go(to: .loadExtension)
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

/// Perpindahan langkah: isi baru datang dari samping sambil menajam.
private struct StepShift: ViewModifier {
    let x: CGFloat
    let amount: Double

    func body(content: Content) -> some View {
        content.offset(x: x).opacity(1 - amount).blur(radius: 8 * amount)
    }
}

/// Pendar di belakang notch, bernapas pelan.
private struct SetupGlow: View {
    @State private var breathing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Ellipse().fill(WaveInk.blue).frame(width: 170, height: 80).offset(x: breathing ? -76 : -60)
            Ellipse().fill(WaveInk.coral).frame(width: 150, height: 74).offset(x: breathing ? 82 : 64)
            Ellipse().fill(WaveInk.violet).frame(width: 180, height: 84).offset(y: breathing ? 16 : 6)
        }
        .blur(radius: 34)
        .opacity(breathing ? 0.5 : 0.36)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) { breathing = true }
        }
    }
}
