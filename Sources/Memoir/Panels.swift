import AppKit
import AVFoundation
import AVKit
import SwiftUI

// MARK: - Titik merah berkedip

/// Indikator rekam yang berdenyut pelan. `active = false` -> diam (mis. saat jeda).
struct BlinkingDot: View {
    var color: Color = .red
    var size: CGFloat = 8
    var active = true

    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .opacity(active && !reduceMotion && dim ? 0.25 : 1)
            .onAppear { syncAnimation() }
            .onChange(of: active) { _, _ in syncAnimation() }
            .onChange(of: reduceMotion) { _, _ in syncAnimation() }
    }

    private func syncAnimation() {
        if active && !reduceMotion {
            dim = false
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                dim = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.2)) { dim = false }
        }
    }
}

// MARK: - Pengaturan

struct SettingsPanel: View {
    @ObservedObject var model: RecorderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                PanelBackButton { model.showingSettings = false }
                Text(L10n.settingsTitle).font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 0)
            }
            .frame(height: 24)

            RoundedScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    section(L10n.settingsLanguageSection) {
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L10n.settingsLanguageTitle).font(.system(size: 12, weight: .medium))
                                Text(L10n.settingsLanguageDetail)
                                    .font(.system(size: 10))
                                    .foregroundColor(.white.opacity(0.5))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            SegmentedPill(options: AppLanguage.allCases,
                                          selection: $model.language,
                                          horizontalPadding: 7,
                                          title: \.title)
                        }
                    }
                    sectionDivider
                    section(L10n.settingsRecordingSection) {
                        toggle(L10n.settingsIncludeNotch,
                               detail: L10n.settingsIncludeNotchDetail,
                               isOn: $model.notchInRecording)
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L10n.settingsCountdownTitle).font(.system(size: 12, weight: .medium))
                                Text(L10n.settingsCountdownDetail)
                                    .font(.system(size: 10))
                                    .foregroundColor(.white.opacity(0.5))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            SegmentedPill(options: CountdownDelay.allCases,
                                          selection: $model.countdownDelay,
                                          horizontalPadding: 7,
                                          title: \.title)
                        }
                        .padding(.top, 2)
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L10n.settingsMicGainTitle).font(.system(size: 12, weight: .medium))
                                Text(L10n.settingsMicGainDetail)
                                    .font(.system(size: 10))
                                    .foregroundColor(.white.opacity(0.5))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            SegmentedPill(options: MicMixGain.allCases,
                                          selection: $model.micMixGain,
                                          horizontalPadding: 6,
                                          title: \.title)
                        }
                        .padding(.top, 2)
                        toggle(L10n.settingsKeepMicStem,
                               detail: L10n.settingsKeepMicStemDetail,
                               isOn: $model.keepMicStem)
                    }
                    sectionDivider
                    section(L10n.settingsTranscriptSection) {
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L10n.settingsTranscriptModeTitle).font(.system(size: 12, weight: .medium))
                                Text(model.transcriptMode == .cepat ? L10n.settingsTranscriptFastDetail
                                                                    : L10n.settingsTranscriptAccurateDetail)
                                    .font(.system(size: 10))
                                    .foregroundColor(.white.opacity(0.5))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            SegmentedPill(options: TranscriptMode.allCases,
                                          selection: $model.transcriptMode,
                                          horizontalPadding: 7,
                                          title: \.title)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(L10n.settingsVocabTitle).font(.system(size: 12, weight: .medium))
                            Text(L10n.settingsVocabDetail)
                                .font(.system(size: 10))
                                .foregroundColor(.white.opacity(0.5))
                                .fixedSize(horizontal: false, vertical: true)
                            TextField(L10n.settingsVocabPlaceholder, text: $model.transcriptVocabulary)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11))
                                .padding(.horizontal, 8).padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
                        }
                        .padding(.top, 4)
                    }
                    sectionDivider
                    section(L10n.settingsWhileRecordingSection) {
                        toggle(L10n.settingsMutedAlert,
                               detail: L10n.settingsMutedAlertDetail,
                               isOn: $model.mutedAlert)
                        info(L10n.settingsMarkHint)
                            .padding(.top, 2)
                    }
                    sectionDivider
                    section(L10n.settingsShortcutsSection) {
                        toggle(L10n.settingsEnableShortcuts, detail: L10n.settingsEnableShortcutsDetail,
                               isOn: $model.shortcutsEnabled)
                        if model.shortcutsEnabled {
                            let actions = HotKeys.Action.allCases
                            VStack(spacing: 6) {
                                ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                                    HStack {
                                        Text(action.title).font(.system(size: 11))
                                        Spacer()
                                        if model.failedShortcuts.contains(action) {
                                            Text(L10n.shortcutInUseByOtherApp)
                                                .font(.system(size: 9))
                                                .foregroundColor(.orange)
                                        }
                                        Text(HotKeys.combos[action]?.display ?? "")
                                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                                            .padding(.horizontal, 8).padding(.vertical, 3)
                                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.12)))
                                    }
                                    .padding(.vertical, 2)
                                    if index < actions.count - 1 {
                                        sectionDivider
                                    }
                                }
                            }
                            .padding(.top, 6)
                        }
                    }
                    sectionDivider
                    section(L10n.settingsAppSection) {
                        toggle(L10n.settingsShowMenuBarIcon,
                               detail: L10n.settingsShowMenuBarIconDetail,
                               isOn: $model.showMenuBarIcon)
                        folderRow
                            .padding(.top, 2)
                        actionRow(L10n.settingsSetupTitle,
                                  detail: L10n.settingsSetupDetail,
                                  buttonTitle: L10n.settingsSetupButton,
                                  icon: "wand.and.stars",
                                  fill: Color.white.opacity(0.14),
                                  a11yLabel: L10n.settingsSetupTitle) {
                            model.showingSettings = false
                            NotificationCenter.default.post(name: .memoirOpenSetupWizard, object: nil)
                        }
                        .padding(.top, 2)
                        actionRow(L10n.menuQuit,
                                  detail: L10n.settingsQuitDetail,
                                  buttonTitle: L10n.settingsQuitButton,
                                  icon: "power",
                                  fill: Color.red,
                                  sheen: true,
                                  a11yLabel: L10n.menuQuit) {
                            NSApp.terminate(nil)
                        }
                        .padding(.top, 2)
                    }
                    sectionDivider
                    // Versi & pembuat, diambil dari Info.plist.
                    Text(L10n.footerCredit(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.4))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
            }
            // Tinggi dibatasi agar panel Settings ringkas dan isinya bisa di-scroll.
            .frame(height: 360)
            .surface(9)
        }
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 1)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .sectionHeaderStyle()
                .padding(.bottom, 1)
            content()
        }
    }

    private func toggle(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn).toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
    }

    private func info(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundColor(.white.opacity(0.55))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var folderRow: some View {
        settingRow(L10n.settingsRecordingsFolderTitle, detail: model.recordingsDirDisplay, singleLineDetail: true) {
            HStack(spacing: 6) {
                if model.isCustomRecordingsDir {
                    let resetShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                    Button { model.resetRecordingsFolder() } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white.opacity(0.85))
                            .frame(width: 26, height: 26)
                            .background(resetShape.fill(Color.white.opacity(0.12)))
                            .hairline(resetShape)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.notch)
                    .accessibilityLabel(L10n.settingsResetFolderHelp)
                    .help(L10n.settingsResetFolderHelp)
                }
                rowButton(L10n.settingsChooseFolderButton,
                          icon: "folder",
                          fill: Color.white.opacity(0.14),
                          a11yLabel: L10n.settingsRecordingsFolderTitle) {
                    model.chooseRecordingsFolder()
                }
            }
        }
    }

    private func actionRow(
        _ title: String,
        detail: String,
        buttonTitle: String,
        icon: String,
        fill: Color,
        sheen: Bool = false,
        a11yLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        settingRow(title, detail: detail) {
            rowButton(buttonTitle, icon: icon, fill: fill, sheen: sheen, a11yLabel: a11yLabel, action: action)
        }
    }

    private func settingRow<Control: View>(
        _ title: String,
        detail: String,
        singleLineDetail: Bool = false,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 12, weight: .medium))
                if singleLineDetail {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.5))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(detail)
                } else {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control()
        }
    }

    private func rowButton(
        _ title: String,
        icon: String,
        fill: Color,
        sheen: Bool = false,
        a11yLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(shape.fill(fill))
                .overlay(sheen ? shape.fill(Theme.sheen).allowsHitTesting(false) : nil)
                .hairline(shape)
                .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .accessibilityLabel(a11yLabel)
    }
}

// MARK: - Detail rekaman: player mini, penanda, potong awal/akhir

/// Tampilan video dari AVPlayer, tanpa kontrol bawaan (kontrol dibuat sendiri di bawahnya).
struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

struct RecordingDetailView: View {
    @ObservedObject var model: RecorderModel
    let file: RecordingFile
    @State private var transcriptQuery = ""
    @State private var confirmRedo = false

    private var playable: Bool { RecorderModel.isPlayable(file.url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PanelBackButton { model.openedRecording = nil }
                MarqueeText(text: file.title, font: .system(size: 13, weight: .semibold), color: .white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if playable {
                    SegmentedPill(options: DetailTab.allCases,
                                  selection: $model.detailTab,
                                  horizontalPadding: 8,
                                  title: \.title)
                        .fixedSize()
                }
                Button { model.reveal(file) } label: {
                    Image(systemName: "folder").font(.system(size: 11))
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(L10n.revealInFinder)
                .help(L10n.revealInFinder)
            }
            .frame(height: 24)

            if playable && model.detailTab == .transkrip {
                transport
                transcriptArea
            } else if playable {
                playerArea
                transport
                markersRow
                trimArea
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "film").font(.system(size: 22)).foregroundColor(.white.opacity(0.5))
                    Text(L10n.unsupportedFormatMessage(file.url.pathExtension.uppercased()))
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                    Button { NSWorkspace.shared.open(file.url) } label: {
                        Text(L10n.openInOtherApp)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(.notch)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 500, alignment: .top)
        .animation(.easeOut(duration: 0.18), value: model.detailTab)
        .onChange(of: file.url) { _, _ in confirmRedo = false }
        .onChange(of: model.detailTab) { _, _ in confirmRedo = false }
    }

    // MARK: Transkrip

    /// Status pekerjaan, daftar baris (klik = lompat ke detik itu), atau ajakan membuat transkrip.
    private var transcriptArea: some View {
        let job = model.transcriptJobs[file.url]
        let transcript = model.detailTranscript
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if confirmRedo && job == nil {
                    Text(L10n.redoConfirmPrompt)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.orange)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    HStack(spacing: 4) {
                        Button { confirmRedo = false } label: {
                            Text(L10n.cancel)
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Color.white.opacity(0.12)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.notch)
                        Button {
                            confirmRedo = false
                            model.startTranscript(file.url)
                        } label: {
                            Text(L10n.redoTitle)
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Color.orange))
                                .foregroundColor(.black)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.notch)
                        .help(L10n.redoConfirmHelp)
                    }
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                } else {
                    Text(L10n.transcriptHeaderCount(transcript?.segments.count))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.white.opacity(0.4))
                    Spacer(minLength: 0)
                    if job == nil, let transcript {
                        if !transcript.segments.isEmpty {
                            transcriptAction(L10n.copyTitle, icon: "doc.on.doc") { model.copyTranscript() }
                            Menu {
                                ForEach(TranscriptFormat.allCases, id: \.self) { format in
                                    Button(".\(format.rawValue)") { model.exportTranscript(file, format: format) }
                                }
                            } label: {
                                Label(L10n.saveTitle, systemImage: "square.and.arrow.down")
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(Capsule().fill(Color.white.opacity(0.1)))
                                    .contentShape(Capsule())
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }
                        transcriptAction(L10n.redoTitle, icon: "arrow.clockwise") { confirmRedo = true }
                    }
                }
            }
            .frame(height: 20)
            .animation(.easeOut(duration: 0.18), value: confirmRedo)

            Group {
                if let job {
                    transcriptStatus(job)
                } else if let transcript, !transcript.segments.isEmpty {
                    let q = transcriptQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                    let filtered = q.isEmpty ? transcript.segments
                        : transcript.segments.filter { $0.text.localizedCaseInsensitiveContains(q) }
                    let activeStart = transcript.segments.last { $0.start <= model.detailTime + 0.05 }?.start
                    VStack(spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundColor(.white.opacity(0.5))
                            TextField(L10n.searchTranscriptPlaceholder, text: $transcriptQuery)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11))
                            if !transcriptQuery.isEmpty {
                                Button { transcriptQuery = "" } label: {
                                    Image(systemName: "xmark.circle.fill").font(.system(size: 10))
                                        .foregroundColor(.white.opacity(0.5))
                                }
                                .buttonStyle(.notch)
                                .accessibilityLabel(L10n.clearTranscriptSearchA11y)
                            }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .surface(7, fill: 0.06)
                        .padding(.horizontal, 4).padding(.top, 4)

                        if filtered.isEmpty {
                            Text(L10n.noMatchingSegments)
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.55))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            transcriptList(filtered, activeStart: activeStart)
                        }
                    }
                } else {
                    transcriptPrompt(empty: transcript != nil)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .surface(9)
        }
        .frame(maxHeight: .infinity)
        // Mengisi sisa tinggi panel (tidak berbagi dengan Spacer di bawahnya).
        .layoutPriority(1)
    }

    private func transcriptList(_ segments: [TranscriptSegment], activeStart: Double?) -> some View {
        // Baris yang sedang diputar disorot berdasarkan seluruh transkrip (bukan hasil filter) agar akurat saat mencari.
        let current = activeStart.flatMap { target in segments.firstIndex { $0.start == target } }
        return ScrollViewReader { proxy in
            RoundedScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                        let on = index == current
                        Button { model.playDetail(from: segment.start) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(Marker.format(segment.start))
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundColor(on ? .green : .white.opacity(0.45))
                                    .frame(width: 44, alignment: .leading)
                                Text(segment.text)
                                    .font(.system(size: 12))
                                    .foregroundColor(.white.opacity(on ? 1 : 0.8))
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6)
                                .fill(on ? Color.white.opacity(0.09) : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.notch)
                        .id(index)
                    }
                }
                .padding(4)
            }
            .onChange(of: current) { _, index in
                guard model.detailPlaying, let index else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(index, anchor: .center) }
            }
        }
    }

    private func transcriptStatus(_ job: TranscriptJob) -> some View {
        VStack(spacing: 10) {
            switch job {
            case .queued:
                Image(systemName: "clock").font(.system(size: 20)).foregroundColor(.white.opacity(0.5))
                transcriptNote(L10n.transcriptQueuedTitle,
                               L10n.transcriptQueuedDetail(RecorderModel.maxTranscripts))
            case .downloading(let progress):
                ProgressView(value: min(max(progress, 0), 1))
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
                    .frame(width: 220)
                transcriptNote(L10n.transcriptDownloadingTitle(Int(progress * 100)),
                               L10n.transcriptDownloadingDetail)
            case .preparing:
                ProgressView().controlSize(.small)
                transcriptNote(L10n.transcriptPreparingTitle,
                               L10n.transcriptPreparingDetail)
            case .running(let progress):
                ProgressView(value: min(max(progress, 0), 1))
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
                    .frame(width: 220)
                transcriptNote(L10n.transcriptRunningTitle(Int(progress * 100)),
                               L10n.transcriptRunningDetail)
            case .failed(let reason):
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20)).foregroundColor(.orange)
                transcriptNote(L10n.transcriptFailedTitle, reason)
            }
            if job.isFailed {
                transcriptPill(L10n.retryTitle) { model.startTranscript(file.url) }
            } else {
                transcriptPill(L10n.cancel) { model.cancelTranscript(file.url) }
            }
        }
        .padding(16)
    }

    private func transcriptPrompt(empty: Bool) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "text.bubble").font(.system(size: 22)).foregroundColor(.white.opacity(0.5))
            transcriptNote(empty ? L10n.noSpeechDetectedTitle : L10n.noTranscriptTitle,
                           empty ? L10n.noSpeechDetectedDetail : L10n.noTranscriptDetail)
            transcriptPill(empty ? L10n.retryTitle : L10n.createTranscriptButton) { model.startTranscript(file.url) }
        }
        .padding(16)
    }

    private func transcriptNote(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.system(size: 12, weight: .medium))
            Text(detail)
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func transcriptPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.14)))
                .contentShape(Capsule())
        }
        .buttonStyle(.notch)
    }

    private func transcriptAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 10, weight: .medium))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(.notch)
    }

    // Video: gambar; audio: ikon gelombang.
    @ViewBuilder
    private var playerArea: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.05))
            if !file.isAudio, let player = model.detailPlayer {
                PlayerSurface(player: player)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            } else {
                Image(systemName: "waveform")
                    .font(.system(size: 34))
                    .foregroundColor(.white.opacity(model.detailPlaying ? 0.85 : 0.4))
            }
            // Lapisan klik Button supaya AVPlayerView tidak menelan klik play/pause dan tetap aksesibel lewat keyboard/VoiceOver.
            Button { model.toggleDetailPlay() } label: {
                Color.white.opacity(0.001)
                    .contentShape(RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.notch)
            .accessibilityLabel(L10n.playbackAccessibility(model.detailPlaying))
        }
        .frame(height: file.isAudio ? 70 : 200)
    }

    private var transport: some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(spacing: 4) {
                skipButton(delta: -5, icon: "gobackward.5", label: L10n.skipBackwardA11y)
                Button { model.toggleDetailPlay() } label: {
                    Image(systemName: model.detailPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 11))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.14)))
                        .contentShape(Circle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(model.detailPlaying ? L10n.pause : L10n.play)
                skipButton(delta: 5, icon: "goforward.5", label: L10n.skipForwardA11y)
            }

            Slider(value: Binding(get: { model.detailTime },
                                  set: { model.seekDetail(to: $0) }),
                   in: 0...max(model.detailDuration, 0.1))
                .controlSize(.small)
                .overlay(alignment: .bottom) {
                    // Titik-titik penanda sejajar di lebar track Slider tanpa menggeser alignment tengah Slider.
                    GeometryReader { geo in
                        if model.detailDuration > 0 {
                            let inset: CGFloat = 6
                            let trackW = max(geo.size.width - inset * 2, 1)
                            ForEach(model.detailMarkers) { marker in
                                let ratio = min(max(marker.time / model.detailDuration, 0), 1)
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 5, height: 5)
                                    .offset(x: inset + trackW * CGFloat(ratio) - 2.5)
                            }
                        }
                    }
                    .frame(height: 5)
                    .offset(y: 4)
                    .allowsHitTesting(false)
                }

            HStack(spacing: 5) {
                Text("\(Marker.format(model.detailTime)) / \(Marker.format(model.detailDuration))")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundColor(.white.opacity(0.65))
                    .fixedSize()
                Button { model.cycleDetailRate() } label: {
                    Text(model.detailRate == 1.0 ? "1x" : model.detailRate == 1.5 ? "1.5x" : "2x")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(L10n.playbackSpeedA11y(model.detailRate))
                .help(L10n.playbackSpeedHelp)

                Button { model.toggleDetailMute() } label: {
                    Image(systemName: model.detailMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 10))
                        .foregroundColor(model.detailMuted ? .orange : .white.opacity(0.75))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.1)))
                        .contentShape(Circle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(model.detailMuted ? L10n.unmuteAudio : L10n.muteAudio)
                .help(model.detailMuted ? L10n.playerMutedHelp : L10n.playerMuteHelp)
            }
        }
    }

    private func skipButton(delta: Double, icon: String, label: String) -> some View {
        Button { model.skipDetail(by: delta) } label: {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.8))
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .disabled(model.detailDuration <= 0)
        .opacity(model.detailDuration > 0 ? 1 : 0.4)
        .accessibilityLabel(label)
        .help(label)
    }

    private var markersRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.markersHeader(model.detailMarkers.count))
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(.white.opacity(0.4))
            if model.detailMarkers.isEmpty {
                Text(L10n.noMarkersHint)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.45))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.detailMarkers) { marker in
                            Button { model.jump(to: marker) } label: {
                                HStack(spacing: 4) {
                                    FlagMarkerIcon(size: 10)
                                    Text(marker.timeText).font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    if let label = marker.label {
                                        Text(label).font(.system(size: 10))
                                    }
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(Color.green.opacity(0.28)))
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.notch)
                        }
                    }
                }
            }
        }
    }

    // Potong awal/akhir tanpa re-encode.
    private var trimArea: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.trimHeader).font(.system(size: 9, weight: .semibold)).foregroundColor(.white.opacity(0.4))
                Spacer()
                Toggle("", isOn: $model.trimming).toggleStyle(.switch).labelsHidden().controlSize(.mini)
            }
            if model.trimming {
                trimSlider(L10n.trimStartLabel, value: $model.trimStart, range: 0...max(model.trimEnd - 1, 0.1))
                trimSlider(L10n.trimEndLabel, value: $model.trimEnd,
                           range: min(model.trimStart + 1, model.detailDuration)...max(model.detailDuration, 0.1))
                HStack(spacing: 6) {
                    Text(L10n.newDuration(Marker.format(max(model.trimEnd - model.trimStart, 0))))
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.55))
                    Spacer()
                    if model.trimBusy {
                        ProgressView().controlSize(.small).scaleEffect(0.7)
                    } else {
                        trimButton(L10n.saveTrimCopy, fill: Color.white.opacity(0.14)) { model.saveTrim(replace: false) }
                        trimButton(L10n.replaceOriginal, fill: Color.red) { model.saveTrim(replace: true) }
                            .help(L10n.replaceOriginalHelp)
                    }
                }
            }
        }
        .padding(8)
        .surface(9)
        .animation(.easeOut(duration: 0.18), value: model.trimming)
    }

    private func trimSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 10)).frame(width: 34, alignment: .leading)
            Slider(value: Binding(get: { value.wrappedValue },
                                  set: { value.wrappedValue = $0; model.seekDetail(to: $0) }),
                   in: range)
                .controlSize(.mini)
            Text(Marker.format(value.wrappedValue))
                .font(.system(size: 10).monospacedDigit())
                .foregroundColor(.white.opacity(0.6))
                .frame(width: 40, alignment: .trailing)
            Button { value.wrappedValue = min(max(model.detailTime, range.lowerBound), range.upperBound) } label: {
                Image(systemName: "scope").font(.system(size: 10))
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .accessibilityLabel(L10n.useCurrentPosition)
            .help(L10n.useCurrentPosition)
        }
    }

    private func trimButton(_ title: String, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill))
                .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
    }
}
