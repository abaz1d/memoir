import AppKit
import SwiftUI

extension Notification.Name {
    static let memoirOpenSettings = Notification.Name("memoir.openSettings")
}

/// Jendela Pengaturan, terpisah dari notch supaya panelnya tetap ringkas.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: RecorderModel
    private var window: NSWindow?

    init(model: RecorderModel) {
        self.model = model
        super.init()
    }

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = L10n.settingsTitle
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 720, height: 440)
        window.animationBehavior = .documentWindow
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(white: 0.1, alpha: 1)
        window.delegate = self
        window.contentView = NSHostingView(rootView: SettingsView(model: model))
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        // Tanpa fokus awal; cincin fokus baru muncul bila memang memakai tombol Tab.
        window.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        window = nil
    }
}

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general, recording, browsers, transcript, shortcuts

    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return L10n.settingsGeneral
        case .recording: return L10n.settingsRecordingSection
        case .browsers: return "Browser"
        case .transcript: return L10n.settingsTranscriptSection
        case .shortcuts: return L10n.settingsShortcutsSection
        }
    }
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .recording: return "record.circle"
        case .browsers: return "puzzlepiece.extension"
        case .transcript: return "text.alignleft"
        case .shortcuts: return "keyboard"
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var model: RecorderModel
    @State private var section: SettingsSection = .general
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pill
    @FocusState private var vocabFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color.white.opacity(0.07)).frame(width: 1)
            ZStack(alignment: .topLeading) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(section.title)
                            .font(.system(size: 20, weight: .bold))
                            .padding(.leading, 4)
                        page
                    }
                    .padding(.horizontal, 26).padding(.top, 34).padding(.bottom, 26)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .id(section)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .offset(y: reduceMotion ? 0 : 14)),
                    removal: .opacity.animation(.easeOut(duration: 0.1))))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundColor(.white)
        .frame(minWidth: 720, minHeight: 440)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        // Cincin fokus biru bawaan macOS diganti cincin putih halus di SettingsButtonStyle.
        .focusEffectDisabled()
        .buttonStyle(SettingsButtonStyle())
    }

    @ViewBuilder
    private var page: some View {
        switch section {
        case .general: general
        case .recording: recording
        case .browsers: browsers
        case .transcript: transcript
        case .shortcuts: shortcuts
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(SettingsSection.allCases) { item in
                let on = section == item
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { section = item }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon)
                            .font(.system(size: 13, weight: .medium))
                            .symbolEffect(.bounce, value: on)
                            .frame(width: 20)
                        Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundColor(.white.opacity(on ? 1 : 0.68))
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.white.opacity(0.13))
                                .matchedGeometryEffect(id: "section", in: pill)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer(minLength: 12)
            Button { QuitController.shared.ask(model) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "power").font(.system(size: 13, weight: .medium)).frame(width: 20)
                    Text(L10n.menuQuit).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundColor(.white.opacity(0.68))
                .padding(.horizontal, 11)
                .frame(height: 34)
                .contentShape(Rectangle())
            }
            .help(L10n.settingsQuitDetail)
            Text(L10n.footerCredit(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 11).padding(.top, 6).padding(.bottom, 14)
        }
        .padding(.horizontal, 10)
        // Ruang untuk tiga tombol jendela.
        .padding(.top, 48)
        .frame(width: 196)
    }

    // MARK: Umum

    @ViewBuilder
    private var general: some View {
        SettingsGroup {
            SettingToggle(icon: "cursorarrow.click", title: L10n.settingsOpenOnClick,
                          detail: L10n.settingsOpenOnClickDetail, isOn: $model.openOnClick)
            SettingsLine()
            SettingToggle(icon: "sun.max", title: L10n.settingsPanelGlow,
                          detail: L10n.settingsPanelGlowDetail, isOn: $model.panelGlow)
            SettingsLine()
            SettingToggle(icon: "menubar.rectangle", title: L10n.settingsShowMenuBarIcon,
                          detail: L10n.settingsShowMenuBarIconDetail, isOn: $model.showMenuBarIcon)
            SettingsLine()
            SettingToggle(icon: "power", title: L10n.settingsLaunchAtLogin,
                          detail: L10n.settingsLaunchAtLoginDetail,
                          isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
        }
        SettingsGroup {
            SettingRow(icon: "globe", title: L10n.settingsLanguageTitle, detail: L10n.settingsLanguageDetail) {
                CapsuleSegment(options: AppLanguage.allCases, selection: $model.language, height: 32) { $0.title }
            }
            SettingsLine()
            SettingRow(icon: "folder", title: L10n.settingsRecordingsFolderTitle, detail: model.recordingsDirDisplay) {
                HStack(spacing: 6) {
                    if model.isCustomRecordingsDir {
                        RoundIconButton(icon: "arrow.counterclockwise", label: L10n.settingsResetFolderHelp, size: 30) {
                            model.resetRecordingsFolder()
                        }
                    }
                    PanelPill(title: L10n.settingsChooseFolderButton, height: 30) { model.chooseRecordingsFolder() }
                }
            }
            SettingsLine()
            SettingRow(icon: "wand.and.stars", title: L10n.settingsSetupTitle, detail: L10n.settingsSetupDetail) {
                PanelPill(title: L10n.settingsSetupButton, height: 30) {
                    NotificationCenter.default.post(name: .memoirOpenSetupWizard, object: nil)
                }
            }
        }
    }

    // MARK: Rekaman

    @ViewBuilder
    private var recording: some View {
        SettingsGroup {
            SettingRow(icon: "timer", title: L10n.settingsCountdownTitle, detail: L10n.settingsCountdownDetail) {
                CapsuleSegment(options: CountdownDelay.allCases, selection: $model.countdownDelay, height: 32) { $0.title }
            }
            SettingsLine()
            SettingRow(icon: "video", title: L10n.resolutionHelp, detail: L10n.settingsResolutionDetail) {
                CapsuleSegment(options: VideoResolution.allCases, selection: $model.resolution, height: 32) { $0.title }
            }
            SettingsLine()
            SettingRow(icon: "slider.horizontal.3", title: L10n.settingsMicGainTitle, detail: L10n.settingsMicGainDetail) {
                CapsuleSegment(options: MicMixGain.allCases, selection: $model.micMixGain, height: 32) { $0.title }
            }
        }
        SettingsGroup {
            SettingToggle(icon: "mic.slash", title: L10n.settingsMutedAlert,
                          detail: L10n.settingsMutedAlertDetail, isOn: $model.mutedAlert)
            SettingsLine()
            SettingToggle(icon: "waveform.badge.mic", title: L10n.settingsKeepMicStem,
                          detail: L10n.settingsKeepMicStemDetail, isOn: $model.keepMicStem)
            SettingsLine()
            SettingToggle(icon: "macbook", title: L10n.settingsIncludeNotch,
                          detail: L10n.settingsIncludeNotchDetail, isOn: $model.notchInRecording)
        }
        Text(L10n.settingsMarkHint)
            .font(.system(size: 12))
            .foregroundColor(.white.opacity(0.62))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
    }

    // MARK: Browser

    @ViewBuilder
    private var browsers: some View {
        Text(L10n.browserIntro)
            .font(.system(size: 12))
            .foregroundColor(.white.opacity(0.65))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
        SettingsGroup { BrowserStatusList(model: model) }
        SettingsGroup {
            SettingRow(icon: "puzzlepiece.extension", title: L10n.browserInstallTitle, detail: L10n.browserInstallDetail) {
                PanelPill(title: L10n.settingsSetupButton, height: 30) {
                    NotificationCenter.default.post(name: .memoirOpenSetupWizard, object: nil)
                }
            }
        }
    }

    // MARK: Transkrip

    private var transcript: some View {
        SettingsGroup {
            SettingRow(icon: "text.alignleft", title: L10n.settingsTranscriptModeTitle,
                       detail: model.transcriptMode == .cepat ? L10n.settingsTranscriptFastDetail
                                                              : L10n.settingsTranscriptAccurateDetail) {
                CapsuleSegment(options: TranscriptMode.allCases, selection: $model.transcriptMode, height: 32) { $0.title }
            }
            SettingsLine()
            VStack(alignment: .leading, spacing: 10) {
                SettingLabel(icon: "character.book.closed", title: L10n.settingsVocabTitle, detail: L10n.settingsVocabDetail)
                TextField(L10n.settingsVocabPlaceholder, text: $model.transcriptVocabulary, axis: .vertical)
                    .textFieldStyle(.plain)
                    .focused($vocabFocused)
                    .tint(.white)
                    .font(.system(size: 13))
                    .lineLimit(2...6)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .inputField(focused: vocabFocused, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .hoverCursor(.text)
                    .padding(.leading, 34)
            }
            .padding(.vertical, 13)
        }
    }

    // MARK: Shortcut

    @ViewBuilder
    private var shortcuts: some View {
        SettingsGroup {
            SettingToggle(icon: "keyboard", title: L10n.settingsEnableShortcuts,
                          detail: L10n.settingsEnableShortcutsDetail, isOn: $model.shortcutsEnabled)
        }
        SettingsGroup {
            ForEach(HotKeys.Action.allCases, id: \.self) { action in
                if action != HotKeys.Action.allCases.first { SettingsLine(inset: 0) }
                HStack(spacing: 10) {
                    Text(action.title).font(.system(size: 13))
                    Spacer(minLength: 8)
                    if model.shortcutsEnabled, model.failedShortcuts.contains(action) {
                        Text(L10n.shortcutInUseByOtherApp).font(.system(size: 11)).foregroundColor(.orange)
                    }
                    HStack(spacing: 4) {
                        ForEach(HotKeys.keycaps(HotKeys.combos[action]?.display ?? ""), id: \.self) { key in
                            Text(key)
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 6)
                                .frame(minWidth: 24, minHeight: 24)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.white.opacity(0.13)))
                        }
                    }
                }
                .frame(height: 44)
            }
        }
        .opacity(model.shortcutsEnabled ? 1 : 0.4)
        .animation(.easeOut(duration: 0.2), value: model.shortcutsEnabled)
    }
}

extension HotKeys {
    /// "⌃⌥Space" -> ["⌃", "⌥", "Space"], untuk digambar sebagai tuts terpisah.
    static func keycaps(_ display: String) -> [String] {
        let modifiers = display.prefix { "⌃⌥⇧⌘".contains($0) }
        let key = display.dropFirst(modifiers.count)
        return modifiers.map(String.init) + (key.isEmpty ? [] : [String(key)])
    }
}

/// Umpan balik tombol di jendela Pengaturan: mengecil sedikit saat ditekan, cincin putih halus saat fokus keyboard.
private struct SettingsButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false

        var body: some View {
            configuration.label
                .brightness(hovered ? 0.08 : 0)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(isFocused ? 0.4 : 0), lineWidth: 1.5))
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: 0.14), value: hovered)
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
                .hoverCursor(.pointer, active: isEnabled)
        }
    }
}

/// Satu kelompok pengaturan yang berhubungan.
struct SettingsGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, 15)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

struct SettingsLine: View {
    /// Garis dimulai sejajar judul, melewati ikon.
    var inset: CGFloat = 34

    var body: some View {
        Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1).padding(.leading, inset)
    }
}

struct SettingLabel: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.white.opacity(0.8))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.65))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

struct SettingRow<Control: View>: View {
    let icon: String
    let title: String
    let detail: String
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: 14) {
            SettingLabel(icon: icon, title: title, detail: detail)
            control()
        }
        .padding(.vertical, 12)
    }
}

/// Baris nyala/mati: seluruh barisnya bisa diklik.
private struct SettingToggle: View {
    let icon: String
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 14) {
                SettingLabel(icon: icon, title: title, detail: detail)
                Capsule()
                    .fill(Color.white.opacity(isOn ? 0.95 : 0.2))
                    .frame(width: 40, height: 24)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(isOn ? Color.black : Color.white).frame(width: 18, height: 18).padding(3)
                    }
                    .animation(.spring(response: 0.3, dampingFraction: 0.68), value: isOn)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "1" : "0")
        .accessibilityAction { isOn.toggle() }
    }
}
