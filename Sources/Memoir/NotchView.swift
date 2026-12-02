import SwiftUI

private struct PageHeightKey: PreferenceKey {
    static var defaultValue: [RecordingMode: CGFloat] = [:]
    static func reduce(value: inout [RecordingMode: CGFloat], nextValue: () -> [RecordingMode: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

private struct MeasuredExpandedHeight: Equatable {
    let key: NotchLayoutKey
    let height: CGFloat
}

private struct ExpandedHeightKey: PreferenceKey {
    static var defaultValue: MeasuredExpandedHeight?
    static func reduce(value: inout MeasuredExpandedHeight?, nextValue: () -> MeasuredExpandedHeight?) {
        value = nextValue() ?? value
    }
}

private struct OpenInNewIcon: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        var p = Path()
        // Kotak dengan sisi kanan-atas terbuka.
        p.move(to: CGPoint(x: 0.52 * w, y: 0.16 * h))
        p.addLine(to: CGPoint(x: 0.24 * w, y: 0.16 * h))
        p.addQuadCurve(to: CGPoint(x: 0.16 * w, y: 0.24 * h), control: CGPoint(x: 0.16 * w, y: 0.16 * h))
        p.addLine(to: CGPoint(x: 0.16 * w, y: 0.76 * h))
        p.addQuadCurve(to: CGPoint(x: 0.24 * w, y: 0.84 * h), control: CGPoint(x: 0.16 * w, y: 0.84 * h))
        p.addLine(to: CGPoint(x: 0.76 * w, y: 0.84 * h))
        p.addQuadCurve(to: CGPoint(x: 0.84 * w, y: 0.76 * h), control: CGPoint(x: 0.84 * w, y: 0.84 * h))
        p.addLine(to: CGPoint(x: 0.84 * w, y: 0.48 * h))
        // Panah mengarah keluar ke kanan atas.
        p.move(to: CGPoint(x: 0.46 * w, y: 0.54 * h))
        p.addLine(to: CGPoint(x: 0.84 * w, y: 0.16 * h))
        p.move(to: CGPoint(x: 0.62 * w, y: 0.16 * h))
        p.addLine(to: CGPoint(x: 0.84 * w, y: 0.16 * h))
        p.addLine(to: CGPoint(x: 0.84 * w, y: 0.38 * h))
        return p
    }
}

private struct GlassOpenOrb: View {
    var body: some View {
        let icon = OpenInNewIcon()
            .stroke(Color.white,
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            .frame(width: 21, height: 21)
            .frame(width: 48, height: 48)

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer {
                icon
                    .glassEffect(.clear.interactive(), in: .circle)
            }
            .materialActiveAppearance(.active)
            .environment(\.controlActiveState, .key)
        } else if #available(macOS 15.0, *) {
            fallbackOrb(icon)
                .materialActiveAppearance(.active)
        } else {
            fallbackOrb(icon)
        }
        #else
        fallbackOrb(icon)
        #endif
    }

    private func fallbackOrb(_ icon: some View) -> some View {
        icon
            .background(.ultraThinMaterial, in: Circle())
            .overlay(
                Circle().strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.12), .white.opacity(0.32)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1
                )
            )
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
    }
}

private struct PipPreviewView: View {
    @ObservedObject var buffer: PreviewBuffer
    let iconSize: CGFloat

    var body: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let image = buffer.image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "video.fill")
                    .font(.system(size: iconSize))
                    .foregroundColor(.white.opacity(0.45))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: iconSize > 12 ? 10 : 4))
    }
}

struct NotchView: View {
    @ObservedObject var model: RecorderModel
    /// File yang sedang dikonfirmasi untuk dihapus dari daftar rekaman.
    @State var confirmDelete: URL?
    @State var sourceZoom = SourceZoomState()
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var confirmDiscard = false
    @State private var previewHovered = false
    @State private var pageHeights: [RecordingMode: CGFloat] = [:]

    private var size: CGSize { model.expanded ? model.expandedSize : model.collapsedSize }
    private var topRadius: CGFloat { model.expanded ? 12 : 6 }
    private var bottomRadius: CGFloat { model.expanded ? 22 : 9 }

    var body: some View {
        ZStack(alignment: .top) {
            NotchAuraBackground(width: size.width + topRadius * 2,
                                height: size.height,
                                topRadius: topRadius,
                                bottomRadius: bottomRadius,
                                topInset: model.topInset,
                                active: model.expanded,
                                markFlash: model.markFlash != nil)

            if model.expanded {
                expandedContent
                    .padding(.top, model.topInset + 6)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                    .frame(width: size.width, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: ExpandedHeightKey.self,
                                               value: MeasuredExpandedHeight(key: model.layoutKey, height: geo.size.height))
                    })
                    .onPreferenceChange(ExpandedHeightKey.self) { measured in
                        if let measured { model.recordMeasuredHeight(measured.height, for: measured.key) }
                    }
                    .transition(Motion.panelContent)
                if model.hasNotch {
                    NetworkStatsView(monitor: model.network, notchWidth: model.notchSize.width,
                                     height: model.topInset)
                        .frame(width: size.width)
                        .transition(Motion.panelContent)
                } else {
                    NetworkStatsView(monitor: model.network, notchWidth: 24, height: model.topInset)
                        .padding(.horizontal, 12)
                        .frame(width: size.width)
                        .transition(Motion.panelContent)
                }
            } else if model.phase != .idle {
                collapsedIndicator
                    .frame(width: size.width, height: size.height)
                    .transition(Motion.panelContent)
            } else if !model.hasNotch {
                idleNonNotchCue
                    .frame(width: size.width, height: size.height)
                    .transition(Motion.panelContent)
            }

            // Klik dua kali di baris notch (dari ping sampai kecepatan internet) saat merekam = tandai momen.
            // Penanganan klik dilakukan oleh monitor .leftMouseDown di NotchController agar selalu responsif meski panel tidak aktif.
            if model.expanded && model.phase == .recording {
                Color.black.opacity(0.01)
                    .frame(width: size.width, height: max(model.topInset, 24))
                    .help(L10n.topBarDoubleClickHelp)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .animation(Motion.spring, value: model.layoutKey)
        .animation(Motion.spring, value: model.expandedSize.height)
        .animation(Motion.spring, value: model.pickerTab)
        .animation(Motion.spring, value: model.openedApp)
        .animation(Motion.spring, value: model.openedWindow)
        .animation(Motion.spring, value: model.showsPreview)
        .onChange(of: model.phase) {
            if model.phase != .recording { confirmDiscard = false }
        }
    }

    private var idleNonNotchCue: some View {
        HStack(spacing: 5) {
            Circle().fill(Color.red.opacity(0.85)).frame(width: 6, height: 6)
            Text("Memoir")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.white.opacity(0.75))
        }
        .accessibilityLabel(L10n.notchPanelA11y)
    }

    // MARK: - Tertutup (sedang merekam)

    private var collapsedIndicator: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                if model.showsPreview {
                    pipImage(iconSize: 9)
                        .frame(width: 36, height: max(model.collapsedSize.height - 6, 14))
                }
                if model.phase == .saving || model.phase == .waiting {
                    ProgressView().controlSize(.small).scaleEffect(0.6)
                } else if model.phase == .countdown {
                    BlinkingDot(color: .orange, size: 8)
                } else {
                    if model.isPaused {
                        Image(systemName: "pause.fill").font(.system(size: 9)).foregroundColor(.white.opacity(0.85))
                    } else {
                        BlinkingDot(color: .red, size: 8)
                    }
                    if model.isMuted && model.activeUsesMic {
                        Image(systemName: "mic.slash.fill").font(.system(size: 10)).foregroundColor(.white.opacity(0.7))
                            .modifier(Pulse(active: model.mutedSpeech))
                    }
                }
                if !model.showsPreview && model.phase == .recording {
                    WaveView(meter: model.meter, active: !model.isPaused)
                        .frame(width: 38, height: 14)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if model.hasNotch {
                Color.clear.frame(width: model.notchSize.width)
            } else {
                Spacer(minLength: 6)
            }

            HStack(spacing: 5) {
                if model.showsPreview {
                    WaveView(meter: model.meter, active: model.phase == .recording && !model.isPaused)
                        .frame(width: 24, height: 14)
                }
                collapsedStatusLabel
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, model.hasNotch ? 10 : 12)
        .animation(.easeOut(duration: 0.2), value: model.markFlash)
        .animation(.easeOut(duration: 0.2), value: model.mutedSpeech)
    }

    private var collapsedStatusLabel: some View {
        Group {
            if let mark = model.markFlash {
                Label {
                    Text(mark.timeText)
                } icon: {
                    FlagMarkerIcon(size: 12)
                }
                .foregroundColor(.white)
            } else if model.mutedSpeech {
                Text(L10n.mutedSpeechCollapsed)
                    .foregroundColor(.white)
                    .modifier(Pulse(active: true))
            } else if model.phase == .waiting {
                Group {
                    if let icon = model.activeBrowserIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                    } else {
                        Image(systemName: "globe")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.85))
                    }
                }
                .frame(width: 16, height: 16)
                .accessibilityLabel(L10n.checkBrowser(model.activeBrowserName))
            } else {
                Text(model.phase == .saving ? L10n.savingShort
                     : model.phase == .countdown ? L10n.countdownShort(model.countdownRemaining)
                     : model.elapsedText)
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
        .transition(.opacity)
    }

    /// Gambar live dari yang sedang direkam; ikon kamera selama gambar pertama belum datang.
    private func pipImage(iconSize: CGFloat) -> some View {
        PipPreviewView(buffer: model.previewBuffer, iconSize: iconSize)
    }

    // MARK: - Terbuka

    @ViewBuilder
    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                switch model.phase {
                case .idle:
                    if model.showingSettings {
                        SettingsPanel(model: model).transition(.opacity)
                    } else if model.showingLibrary {
                        libraryContent.transition(.opacity)
                    } else if model.showingMirror {
                        MirrorPanel(model: model)
                            .id(model.mirrorOpenID)
                            .transition(.opacity)
                    } else {
                        idleContent.transition(.opacity)
                    }
                case .countdown: countdownContent
                case .waiting: waitingContent
                case .recording: recordingContent
                case .saving: savingContent
                }
            }
            .id(model.phase)
            .transition(Motion.phaseChange)
            if model.phase == .idle,
               !model.showingSettings, !model.showingLibrary, !model.showingMirror,
               model.isAnnotating {
                AnnotationDropdownTray(annotation: model.annotation)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if model.phase == .idle || model.message != nil {
                footer
            }
        }
        .foregroundColor(.white)
    }

    private static let tabFill = Color(white: 0.17)
    private static let tabFoot: CGFloat = 8

    private var idleContent: some View {
        let modes = RecordingMode.allCases
        let current = modes.firstIndex(of: model.mode) ?? 0
        let last = modes.count - 1
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(modes.enumerated()), id: \.element) { index, mode in
                    let selected = index == current
                    Button { model.mode = mode } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.icon).font(.system(size: 11))
                            Text(mode.title).font(.system(size: 12, weight: .medium))
                        }
                        .foregroundColor(selected ? .white : .white.opacity(0.55))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if selected {
                                BrowserTabShape(foot: Self.tabFoot, top: 9,
                                                leftFoot: index != 0, rightFoot: index != last)
                                    .fill(Self.tabFill)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.notch)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            pager(current: current, last: last)
        }
    }

    /// Isi panel tiap mode berjajar horizontal; ganti tab = isi lama geser keluar, isi baru geser masuk.
    private func pager(current: Int, last: Int) -> some View {
        let inset: CGFloat = 12
        let width = model.expandedSize.width - 32
        let modes = RecordingMode.allCases
        let height = (pageHeights[model.mode] ?? (model.mode == .tab ? 426 : 62)) + inset * 2
        let shape = PanelShape(topLeft: current == 0 ? 0 : 12, topRight: current == last ? 0 : 12, bottom: 14)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(modes.enumerated()), id: \.element) { index, mode in
                page(for: mode)
                    .frame(width: width - inset * 2, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: PageHeightKey.self, value: [mode: geo.size.height])
                    })
                    .padding(inset)
                    .offset(x: CGFloat(index - current) * width)
                    .allowsHitTesting(index == current)
            }
        }
        .onPreferenceChange(PageHeightKey.self) { pageHeights.merge($0) { $1 } }
        .frame(width: width, height: height, alignment: .topLeading)
        .background(shape.fill(Self.tabFill))
        .clipShape(shape)
    }

    private func page(for mode: RecordingMode) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(mode == .tab && model.audioOnly
                 ? L10n.modeOnlineAudioOnlyHint
                 : mode.hint)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.55))

            if mode == .tab {
                sourcePicker
                audioOnlyToggle
                if model.onlineMic { onlineMicRow }
            }
            if mode == .voiceMemo { micPicker }

            HStack(spacing: 8) {
                if mode == .tab { onlineMicButton }
                NotchActionButton(fill: .red) {
                    model.start()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "record.circle.fill")
                        Text(L10n.startRecording).font(.system(size: 13, weight: .semibold))
                    }
                }
                .disabled(mode == .tab && model.selectedSource == nil)
                .opacity(mode == .tab && model.selectedSource == nil ? 0.4 : 1)
            }
        }
    }

    // MARK: - Menunggu konfirmasi di browser

    private var waitingContent: some View {
        let browser = model.activeBrowserName
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(L10n.waitingInBrowser(browser))
                    .font(.system(size: 14, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 8) {
                waitingStep(1) {
                    HStack(spacing: 5) {
                        Text(L10n.clickIconPrefix)
                        Image(systemName: "puzzlepiece.extension")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white.opacity(0.9))
                        Text(L10n.memoirInToolbar(browser))
                    }
                }
                waitingStep(2) { Text(L10n.pressRecordStep) }
            }
            .font(.system(size: 12))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(9, fill: 0.06)
            NotchActionButton(fill: Color.white.opacity(0.18)) {
                model.stop()
            } label: {
                Text(L10n.cancel).font(.system(size: 13, weight: .semibold))
            }
        }
        .padding(.top, 4)
    }

    private func waitingStep<Content: View>(_ number: Int, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text("\(number)")
                .font(.system(size: 10, weight: .bold))
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.white.opacity(0.14)))
            content().foregroundColor(.white.opacity(0.85))
        }
    }

    private var audioOnlyToggle: some View {
        HStack(spacing: 9) {
            Image(systemName: "waveform").font(.system(size: 12)).foregroundColor(.white.opacity(0.75))
            Text(L10n.audioOnly).font(.system(size: 12, weight: .semibold))
            Toggle("", isOn: $model.audioOnly)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
            Spacer(minLength: 0)
            // Resolusi file rekaman. Tetap dipertahankan di layout agar tinggi kontainer tidak berubah saat Audio only aktif.
            SegmentedPill(options: VideoResolution.allCases,
                          selection: $model.resolution,
                          horizontalPadding: 7,
                          title: \.title)
                .help(L10n.resolutionHelp)
                .opacity(model.audioOnly ? 0 : 1)
                .offset(x: model.audioOnly ? 10 : 0)
                .allowsHitTesting(!model.audioOnly)
                .accessibilityHidden(model.audioOnly)
        }
        .animation(.easeOut(duration: 0.18), value: model.audioOnly)
        .animation(.easeOut(duration: 0.18), value: model.resolution)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .surface(9)
    }

    /// Online: ikutkan mic Anda juga (default mati).
    private var onlineMicButton: some View {
        controlIcon(model.onlineMic ? "mic.fill" : "mic.slash", on: model.onlineMic) {
            model.onlineMic.toggle()
        }
        .accessibilityLabel(model.onlineMic ? L10n.onlineMicOnA11y : L10n.onlineMicOffA11y)
        .help(model.onlineMic ? L10n.onlineMicOnHelp : L10n.onlineMicOffHelp)
    }

    private var recordingContent: some View {
        let label = model.activeLabel
        return VStack(alignment: .leading, spacing: 12) {
            // Preview besar di tengah saat notch di-hover. Klik = langsung pindah ke aplikasi/tab yang direkam.
            if model.showsPreview {
                let previewBox = pipImage(iconSize: 22)
                    .frame(maxWidth: .infinity)
                    .frame(height: previewHeight)
                if model.canFocusRecordingSource {
                    Button { model.focusRecordingSource() } label: {
                        previewBox
                            .overlay {
                                if previewHovered {
                                    GlassOpenOrb()
                                        .transition(.opacity.combined(with: .scale(scale: 0.86)))
                                }
                            }
                            .animation(.easeOut(duration: 0.16), value: previewHovered)
                            .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.notch)
                    .pointingHandCursor()
                    .onHover { previewHovered = $0 }
                    .onDisappear { previewHovered = false }
                    .accessibilityLabel(L10n.focusSourceHelp)
                    .help(L10n.focusSourceHelp)
                } else {
                    previewBox
                }
            }
            if model.mutedSpeech {
                HStack(spacing: 8) {
                    Image(systemName: "mic.slash.fill").foregroundColor(.white.opacity(0.85))
                    Text(L10n.mutedSpeechBanner)
                        .font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 0)
                    Button { model.toggleMute() } label: {
                        Text(L10n.unmute)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.9)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.notch)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.1)))
                .modifier(Pulse(active: true))
                .transition(.opacity)
            }
            HStack(spacing: 8) {
                if model.isPaused {
                    Image(systemName: "pause.fill").font(.system(size: 11)).foregroundColor(.white.opacity(0.85))
                } else {
                    BlinkingDot(color: .red, size: 10)
                }
                Text(model.elapsedText)
                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                    .fixedSize()
                // Gelombang memenuhi sisa ruang di antara timer dan label mode.
                WaveView(meter: model.meter, active: !model.isPaused)
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
                    .padding(.horizontal, 6)
                Label(label.title, systemImage: label.icon)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.6))
                    .fixedSize()
            }
            // Kontrol: ikon aksi (buang, mic, tandai, corat-coret) + tombol gabung jeda & selesai.
            Group {
                if confirmDiscard {
                    discardConfirmRow
                } else {
                    recordingControlsRow
                }
            }
            .animation(.easeOut(duration: 0.16), value: confirmDiscard)
            if model.canAnnotateInRecording && model.isAnnotating {
                AnnotationDropdownTray(annotation: model.annotation)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var recordingControlsRow: some View {
        HStack(spacing: 8) {
            trashButton
            micButton(compact: true)
            flagMarkerButton
            if model.canAnnotateInRecording {
                AnnotateRecordingButton(model: model, annotation: model.annotation)
            }
            Spacer(minLength: 8)
            splitPauseFinishButton
        }
        .disabled(model.isDiscarding)
    }

    private var discardConfirmRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "trash")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.red.opacity(0.95))
            Text(L10n.discardRecordingPrompt)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.92))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button { confirmDiscard = false } label: {
                Text(L10n.cancel)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.14)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            Button {
                confirmDiscard = false
                model.discard()
            } label: {
                Text(L10n.discardAction)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.red))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.red.opacity(0.14)))
        .hairline(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .transition(.opacity)
    }

    private var previewHeight: CGFloat {
        let width = model.expandedSize.width - 32
        guard let aspect = model.previewAspect, aspect > 0 else {
            return (width * 9 / 16).rounded()
        }
        return min(max((width * aspect).rounded(), 200), 340)
    }

    private var flagMarkerButton: some View {
        controlCircleButton(on: model.markFlash != nil) {
            model.addMarker()
        } icon: {
            FlagMarkerIcon(size: 16)
        }
        .accessibilityLabel(L10n.markMomentA11y)
        .help(L10n.markMomentHelp)
    }

    private var countdownContent: some View {
        VStack(spacing: 12) {
            Text("\(model.countdownRemaining)")
                .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundColor(.white)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.2), value: model.countdownRemaining)
            Text(L10n.countdownPreparing)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.65))
            NotchActionButton(fill: Color.white.opacity(0.18)) {
                model.stop()
            } label: {
                Text(L10n.cancel).font(.system(size: 13, weight: .semibold))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    private var savingContent: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(L10n.savingRecording).font(.system(size: 13))
        }
        .padding(.top, 8)
    }

    private var trashButton: some View {
        controlIcon("trash") {
            confirmDiscard = true
        }
        .accessibilityLabel(L10n.discardRecordingA11y)
        .help(L10n.discardRecordingHelp)
    }

    private var splitPauseFinishButton: some View {
        HStack(spacing: 0) {
            Button { model.togglePause() } label: {
                Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(model.isPaused ? .black : .white)
                    .frame(width: 42, height: 36)
                    .background(model.isPaused ? Color.white.opacity(0.92) : Color.white.opacity(0.18))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .accessibilityLabel(model.isPaused ? L10n.resume : L10n.pause)
            .help(model.isPaused ? L10n.resume : L10n.pause)

            Button { model.stop() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "stop.fill").font(.system(size: 11))
                    Text(L10n.stopAndSave).font(.system(size: 13, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(Color.red)
                .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .accessibilityLabel(L10n.stopAndSave)
            .help(L10n.stopAndSave)
        }
        .sheen(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .animation(.easeOut(duration: 0.15), value: model.isPaused)
    }

    /// Tombol ikon bulat netral. Saat aktif (jeda, mute, mic ikut) terisi putih.
    private func controlIcon(_ systemName: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        controlCircleButton(on: on, action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
        }
    }

    private func controlCircleButton<Icon: View>(
        on: Bool = false,
        action: @escaping () -> Void,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        Button(action: action) {
            icon()
                .foregroundColor(on ? .black : .white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(on ? Color.white.opacity(0.9) : Color.white.opacity(0.14)))
                .hairline(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .animation(.easeOut(duration: 0.15), value: on)
    }

    private func micButton(compact: Bool) -> some View {
        let muted = !model.activeUsesMic || model.isMuted
        return controlIcon(muted ? "mic.slash.fill" : "mic.fill", on: muted) {
            model.toggleMute()
        }
        .accessibilityLabel(muted ? L10n.unmuteMicA11y : L10n.muteMicA11y)
        .help(muted ? L10n.micMutedHelp : L10n.micLiveHelp)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let message = model.message {
                statusBanner(message)
            } else {
                Spacer(minLength: 0)
            }
            if model.phase == .idle {
                let inPanel = model.showingLibrary || model.showingSettings || model.showingMirror
                Button { model.isPinned.toggle() } label: {
                    Image(systemName: model.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(model.isPinned ? .black : .white.opacity(0.7))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(model.isPinned ? Color.white.opacity(0.9) : Color.white.opacity(0.12)))
                        .contentShape(Circle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(model.isPinned ? L10n.unpinA11y : L10n.pinA11y)
                .help(model.isPinned ? L10n.pinnedHelp : L10n.pinA11y)

                if !inPanel {
                    AnnotateFooterButton(model: model, annotation: model.annotation)

                    Button { model.showingMirror = true } label: {
                        Image(systemName: "person.crop.square")
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.white.opacity(0.12)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.notch)
                    .accessibilityLabel(L10n.mirrorTitle)
                    .help(L10n.mirrorHelp)

                    Button { model.showingSettings = true } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.white.opacity(0.12)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.notch)
                    .accessibilityLabel(L10n.settingsTitle)
                    .help(L10n.settingsTitle)
                }
                // Kembali dari Rekaman/Pengaturan/Cermin lewat tombol ‹ di kiri judul panel.
                if !inPanel {
                    Button { model.showingLibrary = true } label: {
                        Label(L10n.recordingsTitle, systemImage: "list.bullet")
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.notch)
                    .fixedSize()
                }
            }
        }
    }

    private func statusBanner(_ text: String) -> some View {
        let lower = text.lowercased()
        let warningTokens = [
            "gagal", "berhenti", "belum", "izin", "dipakai", "tidak",
            "failed", "stopped", "not ", "permission", "disabled", "no ",
            "allow", "cannot", "can't", "cancelled", "canceled", "lost", "empty", "select "
        ]
        let isWarning = warningTokens.contains { lower.contains($0) }
        let icon = isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        return HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(isWarning ? 0.9 : 0.7))
            MarqueeText(text: text, font: .system(size: 10), color: .white.opacity(0.85))
            Button { model.message = nil } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white.opacity(0.55))
                    .frame(width: 18, height: 18)
                    .contentShape(Circle())
            }
            .buttonStyle(.notch)
            .accessibilityLabel(L10n.dismissBannerA11y)
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule().fill(Color.white.opacity(isWarning ? 0.14 : 0.08)))
    }
}

private struct AnnotateFooterButton: View {
    let model: RecorderModel
    @ObservedObject var annotation: AnnotationModel

    var body: some View {
        Button { model.toggleAnnotation() } label: {
            Image(systemName: "scribble.variable")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(annotation.isActive ? .black : .white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(annotation.isActive ? Color.white.opacity(0.9) : Color.white.opacity(0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .accessibilityLabel(L10n.annotateTitle)
        .help(L10n.annotateHelp)
    }
}

private struct AnnotateRecordingButton: View {
    let model: RecorderModel
    @ObservedObject var annotation: AnnotationModel

    var body: some View {
        Button { model.toggleAnnotation() } label: {
            Image(systemName: "scribble.variable")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(annotation.isActive ? .black : .white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(annotation.isActive ? Color.white.opacity(0.9) : Color.white.opacity(0.14)))
                .hairline(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .animation(.easeOut(duration: 0.15), value: annotation.isActive)
        .accessibilityLabel(L10n.annotateTitle)
        .help(L10n.annotateHelp)
    }
}

/// Dropdown alat & warna corat-coret yang tampil langsung di dalam card Notch.
private struct AnnotationDropdownTray: View {
    @ObservedObject var annotation: AnnotationModel

    var body: some View {
        HStack(spacing: 6) {
            toolButton(.pointer, active: annotation.tool == .pointer) {
                annotation.selectPointer()
            }

            divider

            ForEach([AnnotationTool.pen, .rect, .arrow]) { item in
                toolButton(item, active: annotation.tool == item) {
                    annotation.selectDrawingTool(item)
                }
            }

            divider

            ForEach(AnnotationColor.allCases) { swatch in
                let on = annotation.color == swatch
                Button { annotation.selectColor(swatch) } label: {
                    Circle()
                        .fill(swatch.swiftUIColor)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(.white, lineWidth: on ? 2 : 0))
                        .frame(width: 22, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(swatch.rawValue)
            }

            Spacer(minLength: 0)

            Button { annotation.undo() } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(annotation.canUndo ? 0.85 : 0.3))
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.08)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .disabled(!annotation.canUndo)
            .accessibilityLabel(L10n.annotateUndo)
            .help(L10n.annotateUndo)

            Button { annotation.clear() } label: {
                BroomIcon(size: 13)
                    .foregroundColor(.white.opacity(annotation.hasStrokes ? 0.85 : 0.3))
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.08)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .disabled(!annotation.hasStrokes)
            .accessibilityLabel(L10n.annotateClear)
            .help(L10n.annotateClear)

            Button {
                withAnimation(Motion.spring) {
                    annotation.deactivate(clearStrokes: true)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white.opacity(0.75))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.white.opacity(0.14)))
                    .contentShape(Circle())
            }
            .buttonStyle(.notch)
            .accessibilityLabel(L10n.annotateClose)
            .help(L10n.annotateClose)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .surface(10, fill: 0.08)
    }

    private func toolButton(_ item: AnnotationTool, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: item.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(active ? .black : .white.opacity(0.85))
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(active ? Color.white.opacity(0.92) : Color.white.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .accessibilityLabel(item.title)
        .help(item.title)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 1, height: 16)
            .padding(.horizontal, 1)
    }
}
