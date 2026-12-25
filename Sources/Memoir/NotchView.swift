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

/// Tombol di tengah pratinjau. Bentuknya sama dengan tombol utama lain di Memoir: putih dengan ikon hitam.
private struct OpenSourceButton: View {
    var body: some View {
        OpenInNewIcon()
            .stroke(Color.black, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .frame(width: 20, height: 20)
            .frame(width: 44, height: 44)
            .background(Circle().fill(Color.white))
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
    @State var sourceZoom = SourceZoomState()
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var confirmDiscard = false
    @State private var showingRecordingExtras = false
    @State private var previewHovered = false
    @State private var pageHeights: [RecordingMode: CGFloat] = [:]

    private var size: CGSize { model.expanded ? model.expandedSize : (model.notchHandoff?.size ?? model.collapsedSize) }
    private var topRadius: CGFloat { model.expanded ? 20 : model.notchHandoff != nil ? CueCardController.topRadius : (model.peekMessage != nil ? 12 : 6) }
    private var bottomRadius: CGFloat { model.expanded ? 46 : model.notchHandoff.map { $0.bottomRadius } ?? (model.showsAnnotationTools ? 14 : model.peekMessage != nil ? 24 : 9) }

    var body: some View {
        ZStack(alignment: .top) {
            NotchAuraBackground(width: size.width + topRadius * 2,
                                height: size.height,
                                topRadius: topRadius,
                                bottomRadius: bottomRadius,
                                topInset: model.topInset,
                                active: model.expanded && model.panelGlow,
                                markFlash: model.markFlash != nil)

            if model.expanded {
                expandedContent
                    .padding(.top, model.topInset + 6)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .frame(width: size.width, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: ExpandedHeightKey.self,
                                               value: MeasuredExpandedHeight(key: model.layoutKey, height: geo.size.height))
                    })
                    .onPreferenceChange(ExpandedHeightKey.self) { measured in
                        if let measured { model.recordMeasuredHeight(measured.height, for: measured.key) }
                    }
                    .transition(Motion.page)
                if model.hasNotch {
                    NetworkStatsView(monitor: model.network, notchWidth: model.notchSize.width,
                                     height: model.topInset, trailingReserve: NotchTopControls.width(for: model.phase) + 24)
                        .frame(width: size.width)
                        .transition(Motion.panelContent)
                } else {
                    NetworkStatsView(monitor: model.network, notchWidth: 24, height: model.topInset,
                                     trailingReserve: NotchTopControls.width(for: model.phase) + 24)
                        .frame(width: size.width)
                        .transition(Motion.panelContent)
                }
            } else if model.notchHandoff != nil {
                // Sedang bertukar bentuk dengan contekan: hanya hitam polos.
                EmptyView()
            } else if model.showsAnnotationTools {
                AnnotationNotchTools(model: model)
                    .frame(width: size.width, height: model.collapsedBarHeight)
                    .transition(Motion.panelContent)
            } else if model.phase != .idle {
                collapsedIndicator
                    .frame(width: size.width, height: model.collapsedBarHeight)
                    .transition(Motion.panelContent)
            } else if let job = model.collapsedTranscript {
                collapsedTranscriptIndicator(job)
                    .frame(width: size.width, height: model.collapsedBarHeight)
                    .transition(Motion.panelContent)
            } else if !model.hasNotch {
                idleNonNotchCue
                    .frame(width: size.width, height: model.collapsedBarHeight)
                    .transition(Motion.panelContent)
            }

            if !model.expanded, let peek = model.peekMessage {
                Text(peek)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .frame(width: size.width, height: RecorderModel.peekHeight - 6)
                    .padding(.top, model.collapsedBarHeight)
                    .transition(.opacity)
            }

            if model.showsDock, model.showsAnnotationTools {
                AnnotationTray(annotation: model.annotation)
                    .padding(.top, size.height + RecorderModel.dockGap)
                    // Keluar dari balik panel sambil mendorong dock ke bawah.
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: -26)).combined(with: .scale(scale: 0.86, anchor: .top)),
                        removal: .opacity.animation(.easeOut(duration: 0.1))))
            }

            if model.showsDock {
                DockBar(model: model)
                    .padding(.top, size.height + model.annotationTrayExtent + RecorderModel.dockGap)
                    // Dock muncul sedikit setelah panel mulai membesar, dan hilang lebih dulu.
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: -8))
                            .animation(.easeOut(duration: 0.22).delay(0.12)),
                        removal: .opacity.animation(.easeOut(duration: 0.1))))
            }

            // Klik dua kali di baris notch (dari ping sampai kecepatan internet) saat merekam = tandai momen.
            // Penanganan klik dilakukan oleh monitor .leftMouseDown di NotchController agar selalu responsif meski panel tidak aktif.
            if model.expanded && model.phase == .recording {
                Color.black.opacity(0.01)
                    .frame(width: size.width, height: max(model.topInset, 24))
                    .tip(L10n.topBarDoubleClickHelp)
            }

            // Di atas lapisan klik dua kali, supaya tombolnya tetap menerima klik saat merekam.
            if model.expanded {
                NotchTopControls(model: model)
                    .padding(.trailing, 14)
                    .frame(width: size.width, height: model.topInset, alignment: .trailing)
                    .transition(Motion.panelContent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .animation(Motion.spring, value: model.layoutKey)
        .animation(Motion.spring, value: model.expandedSize.height)
        .animation(Motion.spring, value: model.collapsedTranscript != nil)
        .animation(Motion.open, value: model.isNotchHovered)
        .animation(Motion.open, value: model.peekMessage)
        .animation(Motion.spring, value: model.pickerTab)
        .animation(Motion.spring, value: model.openedApp)
        .animation(Motion.spring, value: model.openedWindow)
        .animation(Motion.spring, value: model.showsPreview)
        .onChange(of: model.phase) {
            if model.phase != .recording {
                confirmDiscard = false
                showingRecordingExtras = false
            }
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

    /// Transkrip berjalan di latar: cincin di kiri notch, persen di kanan.
    private func collapsedTranscriptIndicator(_ job: TranscriptJob) -> some View {
        HStack(spacing: 0) {
            TranscriptBadge(job: job, done: false)
                .frame(maxWidth: .infinity, alignment: .leading)
            if model.hasNotch { Color.clear.frame(width: model.notchSize.width) }
            Text(job.percent.map { "\($0)%" } ?? "…")
                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, model.hasNotch ? 10 : 12)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Tertutup (sedang merekam)

    private var collapsedIndicator: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                if model.showsPreview {
                    pipImage(iconSize: 9)
                        .frame(width: 36, height: max(model.collapsedBarHeight - 6, 14))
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
                    collapsedTape.frame(width: 38, height: 16)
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
                    collapsedTape.frame(width: 28, height: 16)
                }
                collapsedStatusLabel
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, model.hasNotch ? 10 : 12)
        .animation(.easeOut(duration: 0.2), value: model.markFlash)
        .animation(.easeOut(duration: 0.2), value: model.mutedSpeech)
    }

    private var collapsedTape: some View {
        TapeView(tape: model.tape, solo: model.activeMode == .voiceMemo,
                 active: model.phase == .recording && !model.isPaused, fps: 15)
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
                    if model.showingLibrary {
                        LibraryPanel(model: model).transition(Motion.page)
                    } else if model.showingMirror {
                        MirrorPanel(model: model)
                            .id(model.mirrorOpenID)
                            .transition(Motion.page)
                    } else if model.showingHome {
                        HomePanel(model: model).transition(Motion.page)
                    } else {
                        idleContent.transition(Motion.page)
                    }
                case .countdown: countdownContent
                case .waiting: waitingContent
                case .recording: recordingContent
                case .saving: savingContent
                }
            }
            .id(model.phase)
            .transition(Motion.phaseChange)
            if let notice = model.notice {
                NoticeCard(model: model, notice: notice)
                    .id(model.message)
                    .transition(Motion.tray(from: .bottom))
            }
        }
        .foregroundColor(.white)
    }

    /// Halaman Online dan Offline berjajar horizontal; pindah lewat dock = isi lama geser keluar, isi baru geser masuk.
    private var idleContent: some View {
        let modes = RecordingMode.allCases
        let current = modes.firstIndex(of: model.mode) ?? 0
        let width = model.expandedSize.width - 32
        let height = pageHeights[model.mode] ?? (model.mode == .tab ? 360 : 300)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(modes.enumerated()), id: \.element) { index, mode in
                page(for: mode)
                    .frame(width: width, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: PageHeightKey.self, value: [mode: geo.size.height])
                    })
                    .offset(x: CGFloat(index - current) * (width + 32))
                    .allowsHitTesting(index == current)
                    .hoverCursorsEnabled(index == current)
                    .accessibilityHidden(index != current)
            }
        }
        .onPreferenceChange(PageHeightKey.self) { pageHeights.merge($0) { $1 } }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }

    @ViewBuilder
    private func page(for mode: RecordingMode) -> some View {
        switch mode {
        case .tab:
            VStack(alignment: .leading, spacing: 12) {
                sourcePicker
                onlineRail
            }
        case .voiceMemo:
            offlinePage
        }
    }

    // MARK: - Menunggu konfirmasi di browser

    private var waitingContent: some View {
        let browser = model.activeBrowserName
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(L10n.waitingInBrowser(browser))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                PanelPill(title: L10n.cancel, height: 30) { model.stop() }
            }
            HStack(spacing: 10) {
                Circle().fill(Self.beaconPink)
                    .overlay(Circle().fill(Color.white).frame(width: 6, height: 6))
                    .frame(width: 18, height: 18)
                Text(L10n.waitingClickIcon(browser))
                    .foregroundColor(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .homeCard()
        }
    }

    /// Sama dengan warna ikon ekstensi selagi menunggu.
    private static let beaconPink = Color(red: 1, green: 45 / 255, blue: 125 / 255)

    private var recordingContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.mutedSpeech { mutedSpeechBanner }
            if model.showsPreview && model.previewLarge {
                recordingPreview
                    .frame(maxWidth: .infinity)
                    .frame(height: previewHeight)
            }
            HStack(spacing: 16) {
                if model.showsPreview && !model.previewLarge {
                    recordingPreview.frame(width: 196, height: 110)
                }
                recordingSummary
            }
            .padding(12)
            .homeCard()

            TapeView(tape: model.tape, solo: model.activeMode == .voiceMemo,
                     active: !model.isPaused, markers: model.markers)
                .frame(height: 62)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .homeCard()

            // ZStack, bukan Group: Group membagikan .animation ke tiap baris, jadi baris yang baru masuk tidak ikut bergerak.
            ZStack {
                if confirmDiscard {
                    discardConfirmRow
                } else if showingRecordingExtras {
                    recordingExtrasRow
                } else {
                    recordingControlsRow
                }
            }
            .frame(height: 48)
            .padding(.top, 4)
            .disabled(model.isDiscarding)
            .animation(.spring(response: 0.36, dampingFraction: 0.8), value: confirmDiscard)
            .animation(.spring(response: 0.36, dampingFraction: 0.8), value: showingRecordingExtras)
        }
    }

    /// Gambar live sumbernya. Klik = buka yang sedang direkam; tombol sudut = perbesar/kecilkan.
    private var recordingPreview: some View {
        let help = model.isRecordingDisplay ? L10n.showRecordedScreen : L10n.showRecordedSource
        return ZStack(alignment: .bottomTrailing) {
            Button { model.openRecordingSource() } label: {
                pipImage(iconSize: 22)
                    .overlay {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(Color.black.opacity(previewHovered ? 0.38 : 0))
                            OpenSourceButton()
                                .scaleEffect(previewHovered ? 1 : 0.6)
                                .blur(radius: previewHovered ? 0 : 5)
                                .opacity(previewHovered ? 1 : 0)
                        }
                        .allowsHitTesting(false)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 13))
            }
            .buttonStyle(.notch)
            .disabled(model.phase != .recording)
            .accessibilityLabel(help)
            .tip(help)
            Button {
                withAnimation(Motion.spring) { model.previewLarge.toggle() }
            } label: {
                Image(systemName: model.previewLarge ? "arrow.down.right.and.arrow.up.left"
                                                     : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.black.opacity(0.72)))
                    .contentShape(Circle())
            }
            .buttonStyle(.notch)
            .padding(7)
            .accessibilityLabel(model.previewLarge ? L10n.previewShrink : L10n.previewEnlarge)
            .tip(model.previewLarge ? L10n.previewShrink : L10n.previewEnlarge)
        }
        // Di wadahnya, bukan di tombolnya: ikon tidak berkedip saat kursor lewat tombol perbesar.
        .onHover { previewHovered = $0 }
        .onDisappear { previewHovered = false }
        .animation(.spring(response: 0.32, dampingFraction: 0.68), value: previewHovered)
    }

    private var recordingSummary: some View {
        let isMemo = model.activeMode == .voiceMemo
        let source = isMemo ? nil : model.sourceSummary(model.activeSource)
        let title = isMemo ? L10n.homeOfflineTitle : (source?.title ?? model.activeLabel.title)
        let kind = isMemo ? L10n.recordingMicCount(model.selectedMicIDs.count)
            : (model.activeAudioOnly ? L10n.onlineAudioLabel : (source?.kind ?? model.activeLabel.title))
        let detail = model.isPaused ? L10n.pausedLabel
            : (model.isMuted && model.activeUsesMic ? L10n.mutedSpeechCollapsed : kind)
        return VStack(alignment: .leading, spacing: 1) {
            MarqueeText(text: title, font: .system(size: 13, weight: .semibold), color: .white)
            Text(detail)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.62))
                .lineLimit(1)
            HStack(spacing: 11) {
                if model.isPaused {
                    Circle().fill(Color.white.opacity(0.4)).frame(width: 12, height: 12)
                } else {
                    BlinkingDot(color: .red, size: 12)
                }
                Text(model.elapsedText)
                    .font(.system(size: 36, weight: .semibold, design: .rounded).monospacedDigit())
                    .fixedSize()
            }
            .padding(.top, 4)
        }
        .padding(.leading, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var mutedSpeechBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "mic.slash.fill").foregroundColor(.white.opacity(0.85))
            Text(L10n.mutedSpeechBanner)
                .font(.system(size: 12, weight: .medium))
            Spacer(minLength: 0)
            Button { model.toggleMute() } label: {
                Text(L10n.unmute)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 13)
                    .frame(height: 28)
                    .background(Capsule().fill(Color.white))
                    .contentShape(Capsule())
            }
            .buttonStyle(.notch)
        }
        .padding(.leading, 14).padding(.trailing, 7)
        .frame(height: 42)
        .background(Capsule().fill(Color.white.opacity(0.12)))
        .modifier(Pulse(active: true))
        .transition(.opacity)
    }

    /// Mic, menu lain, dan alat gambar di kiri; tandai–jeda–contekan di tengah; selesai di kanan.
    /// Kiri dan kanan sama lebar supaya jeda tepat di tengah. Saat alat gambar melebar, tombol lain bergeser dan meringkas.
    private var recordingControlsRow: some View {
        let muted = !model.activeUsesMic || model.isMuted
        let drawing = model.showsAnnotationTools
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                PanelPill(title: muted ? "Mute" : "Mic", icon: muted ? "mic.slash.fill" : "mic.fill", on: muted,
                          compact: drawing) {
                    model.toggleMute()
                }
                .accessibilityLabel(muted ? L10n.unmuteMicA11y : L10n.muteMicA11y)
                .tip(muted ? L10n.micMutedHelp : L10n.micLiveHelp)
                // Semua tombol keluar dari letak ⋯: yang di kirinya ke kiri, yang di kanannya ke kanan.
                .popIn(0, shift: 44)
                roundButton("ellipsis", label: L10n.moreTools) { showingRecordingExtras = true }
                    .popIn(0, spin: 120)
                if model.canAnnotateInRecording { AnnotationInlineButton(model: model).popIn(0) }
            }
            .fixedSize()
            .frame(maxWidth: drawing ? nil : .infinity, alignment: .leading)

            HStack(spacing: 12) {
                flagMarkerButton
                Button { model.togglePause() } label: {
                    Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.black)
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(Color.white))
                        .contentShape(Circle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(model.isPaused ? L10n.resume : L10n.pause)
                .tip(model.isPaused ? L10n.resume : L10n.pause)
                CueCardToggle(large: true)
            }
            .fixedSize()
            .popIn(1)

            Button { model.stop() } label: {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.white).frame(width: 11, height: 11)
                    if !drawing {
                        Text(L10n.stopAndSave).font(.system(size: 13, weight: .semibold)).transition(.opacity)
                    }
                }
                .foregroundColor(.white)
                .padding(.leading, drawing ? 0 : 15).padding(.trailing, drawing ? 0 : 18)
                .frame(minWidth: 40)
                .frame(height: 40)
                .background(Capsule().fill(Color.white.opacity(0.18)))
                .contentShape(Capsule())
            }
            .buttonStyle(.notch)
            .fixedSize()
            .accessibilityLabel(L10n.stopAndSave)
            .tip(L10n.stopAndSave)
            .popIn(2)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .animation(Motion.spring, value: drawing)
        // Kembali dari menu ⋯: mekar dari tempat tombolnya.
        .transition(Motion.tray(from: UnitPoint(x: 0.21, y: 0.5)))
    }

    /// Isi tombol ⋯: menggantikan baris kontrol di tempat yang sama.
    private var recordingExtrasRow: some View {
        HStack(spacing: 8) {
            CameraBubblePill().popIn(0)
            PanelPill(title: L10n.discardAction, icon: "trash") {
                showingRecordingExtras = false
                confirmDiscard = true
            }
            .accessibilityLabel(L10n.discardRecordingA11y)
            .tip(L10n.discardRecordingHelp)
            .popIn(1)
            Spacer(minLength: 0)
            roundButton("xmark", label: L10n.closeMore) { showingRecordingExtras = false }
                .popIn(1, spin: -120)
        }
        // Tersedot balik ke letak ⋯ saat ditutup.
        .transition(Motion.tray(from: UnitPoint(x: 0.21, y: 0.5), pull: 0.45))
    }

    private var discardConfirmRow: some View {
        HStack(spacing: 8) {
            Text(L10n.discardRecordingPrompt)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            PanelPill(title: L10n.cancel) { confirmDiscard = false }
            Button {
                confirmDiscard = false
                model.discard()
            } label: {
                Text(L10n.discardAction)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 40)
                    .background(Capsule().fill(Color.red.opacity(0.75)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.notch)
        }
        .padding(.leading, 6)
        .transition(Motion.tray(from: .center))
    }

    private func roundButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        controlIcon(icon, action: action)
            .accessibilityLabel(label)
            .tip(label)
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
                // Bendera ditancapkan: terangkat, menghujam, lalu bergoyang.
                .keyframeAnimator(initialValue: FlagPlant(), trigger: model.markers.count) { flag, pose in
                    flag
                        .rotationEffect(.degrees(pose.angle), anchor: .bottomLeading)
                        .scaleEffect(pose.scale)
                        .offset(y: pose.lift)
                } keyframes: { _ in
                    KeyframeTrack(\.lift) {
                        CubicKeyframe(-9, duration: 0.13)
                        SpringKeyframe(0, duration: 0.4, spring: .bouncy)
                    }
                    KeyframeTrack(\.angle) {
                        CubicKeyframe(-16, duration: 0.13)
                        CubicKeyframe(15, duration: 0.15)
                        CubicKeyframe(-8, duration: 0.14)
                        SpringKeyframe(0, duration: 0.35, spring: .bouncy)
                    }
                    KeyframeTrack(\.scale) {
                        CubicKeyframe(1.22, duration: 0.13)
                        SpringKeyframe(1, duration: 0.35, spring: .bouncy)
                    }
                }
        }
        .accessibilityLabel(L10n.markMomentA11y)
        .tip(L10n.markMomentHelp)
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
}

private struct FlagPlant {
    var lift: CGFloat = 0
    var angle: Double = 0
    var scale: CGFloat = 1
}

private struct CameraBubblePill: View {
    @ObservedObject private var bubble = CameraBubbleController.shared

    var body: some View {
        PanelPill(title: L10n.bubbleShort, icon: "web.camera", on: bubble.isVisible) { bubble.toggle() }
            .accessibilityLabel(L10n.bubbleTitle)
            .tip(L10n.bubbleHelp)
    }
}
