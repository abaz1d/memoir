import AppKit
import AVFoundation
import AVKit
import SwiftUI

// MARK: - Titik merah berkedip

/// Indikator rekam yang berdenyut pelan. `active = false` -> diam (mis. saat jeda).
///
/// Kedipnya dijalankan Core Animation, bukan SwiftUI: selama merekam titik ini berkedip berjam-jam, dan animasi
/// SwiftUI yang berulang membuat aplikasi menghitung ulang tampilannya di tiap refresh layar (60-120x per detik).
struct BlinkingDot: View {
    var color: Color = .red
    var size: CGFloat = 8
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        BlinkingDotLayer(color: NSColor(color), blinking: active && !reduceMotion)
            .frame(width: size, height: size)
            .allowsHitTesting(false)
    }
}

private struct BlinkingDotLayer: NSViewRepresentable {
    let color: NSColor
    let blinking: Bool

    func makeNSView(context: Context) -> BlinkingDotNSView { BlinkingDotNSView() }

    func updateNSView(_ view: BlinkingDotNSView, context: Context) {
        view.update(color: color, blinking: blinking)
    }
}

private final class BlinkingDotNSView: NSView {
    private static let key = "blink"
    private let dot = CALayer()
    private var blinking = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(dot)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) tidak dipakai") }

    func update(color: NSColor, blinking: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.backgroundColor = color.cgColor
        CATransaction.commit()
        self.blinking = blinking
        sync()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.frame = bounds
        dot.cornerRadius = min(bounds.width, bounds.height) / 2
        CATransaction.commit()
    }

    /// Core Animation membuang animasi saat view lepas dari jendela; pasang lagi begitu kembali.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sync()
    }

    private func sync() {
        guard blinking, window != nil else {
            dot.removeAnimation(forKey: Self.key)
            return
        }
        guard dot.animation(forKey: Self.key) == nil else { return }
        let blink = CABasicAnimation(keyPath: "opacity")
        blink.fromValue = 1
        blink.toValue = 0.25
        blink.duration = 0.7
        blink.autoreverses = true
        blink.repeatCount = .infinity
        blink.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        blink.isRemovedOnCompletion = false
        blink.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        dot.add(blink, forKey: Self.key)
    }
}

// MARK: - Detail rekaman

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

/// Detail satu rekaman: gambar + gelombang di atas, tombol putar di tengah, transkrip berjalan di bawah.
struct RecordingDetailView: View {
    @ObservedObject var model: RecorderModel
    let file: RecordingFile
    @State private var transcriptQuery = ""
    @State private var confirmRedo = false
    @State private var sharing = false
    @State private var largeVideo = false
    @State private var peaks: [Float]?

    private var playable: Bool { RecorderModel.isPlayable(file.url) }
    private var showsTranscript: Bool { model.detailTab == .transkrip && !model.trimming }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if playable {
                if largeVideo && !file.isAudio {
                    video.frame(maxWidth: .infinity).frame(height: 320)
                }
                playerCard
                if model.trimming { trimRow } else { transport }
                if !model.trimming && !model.detailMarkers.isEmpty { markersRow }
                if showsTranscript { transcriptArea.transition(.opacity) }
            } else {
                unsupported
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.detailTab)
        .animation(.easeOut(duration: 0.18), value: model.trimming)
        .animation(.easeOut(duration: 0.15), value: sharing)
        .animation(Motion.spring, value: largeVideo)
        .onChange(of: model.detailTab) { _, _ in confirmRedo = false }
        .task(id: file.url, priority: .utility) {
            peaks = await WaveformLoader.shared.peaks(for: file.url)
        }
    }

    // MARK: Kepala

    private var header: some View {
        HStack(spacing: 7) {
            if sharing {
                shareRow
            } else {
                RoundIconButton(icon: "chevron.left", label: L10n.backTitle) { model.openedRecording = nil }
                MarqueeText(text: file.displayTitle, font: .system(size: 14, weight: .semibold), color: .white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 5)
                    .tip(file.title)
                if playable {
                    PanelPill(title: L10n.trimTitle, icon: "scissors", on: model.trimming, height: 34) {
                        model.trimming.toggle()
                    }
                }
                PanelPill(title: L10n.shareTitle, icon: "square.and.arrow.up", height: 34) { sharing = true }
            }
        }
        .frame(height: 34)
    }

    @ViewBuilder
    private var shareRow: some View {
        if let transcript = model.detailTranscript, !transcript.segments.isEmpty {
            PanelPill(title: L10n.copyTextTitle, icon: "doc.on.doc", height: 34) {
                model.copyTranscript()
                sharing = false
            }
            Menu {
                ForEach(TranscriptFormat.allCases, id: \.self) { format in
                    Button(".\(format.rawValue)") { model.exportTranscript(file, format: format) }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "square.and.arrow.down").font(.system(size: 12, weight: .semibold))
                    Text(L10n.saveTextTitle).font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Capsule().fill(Color.white.opacity(0.12)))
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .hoverCursor(.pointer)
            .fixedSize()
        }
        PanelPill(title: "AirDrop", icon: "dot.radiowaves.left.and.right", height: 34) {
            model.airDrop(file)
            sharing = false
        }
        .tip(L10n.airDropHelp)
        PanelPill(title: "Finder", icon: "folder", height: 34) {
            model.reveal(file)
            sharing = false
        }
        .tip(L10n.revealInFinder)
        Spacer(minLength: 0)
        RoundIconButton(icon: "xmark", label: L10n.closeMore) { sharing = false }
    }

    private var unsupported: some View {
        VStack(spacing: 12) {
            Image(systemName: "film").font(.system(size: 22)).foregroundColor(.white.opacity(0.6))
            Text(L10n.unsupportedFormatMessage(file.url.pathExtension.uppercased()))
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.7))
                .multilineTextAlignment(.center)
            PanelPill(title: L10n.openInOtherApp, height: 34) { NSWorkspace.shared.open(file.url) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .homeCard()
    }

    // MARK: Gambar & gelombang

    @ViewBuilder
    private var video: some View {
        if let player = model.detailPlayer {
            ZStack(alignment: .bottomTrailing) {
                PlayerSurface(player: player)
                // Lapisan klik supaya AVPlayerView tidak menelan klik putar/jeda dan tetap aksesibel lewat VoiceOver.
                Button { model.toggleDetailPlay() } label: {
                    Color.white.opacity(0.001).contentShape(Rectangle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(L10n.playbackAccessibility(model.detailPlaying))
                Button { largeVideo.toggle() } label: {
                    Image(systemName: largeVideo ? "arrow.down.right.and.arrow.up.left"
                                                 : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.black.opacity(0.72)))
                        .contentShape(Circle())
                }
                .buttonStyle(.notch)
                .padding(6)
                .accessibilityLabel(largeVideo ? L10n.previewShrink : L10n.previewEnlarge)
                .tip(largeVideo ? L10n.previewShrink : L10n.previewEnlarge)
            }
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
    }

    private var playerCard: some View {
        HStack(spacing: 16) {
            if !file.isAudio && !largeVideo {
                video.frame(width: 146, height: 84)
            }
            VStack(spacing: 6) {
                scrubber.frame(height: 60)
                HStack {
                    Text(Marker.format(model.detailTime))
                    Spacer()
                    Text(Marker.format(model.detailDuration))
                }
                .font(.system(size: 11).monospacedDigit())
                .foregroundColor(.white.opacity(0.68))
            }
        }
        .padding(12)
        .homeCard()
    }

    private var scrubber: some View {
        GeometryReader { geo in
            let duration = model.detailDuration
            let width = max(geo.size.width, 1)
            ZStack(alignment: .topLeading) {
                WaveformView(peaks: peaks, progress: duration > 0 ? model.detailTime / duration : 0,
                             marks: duration > 0 ? model.detailMarkers.map { $0.time / duration } : [])
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { value in
                            guard duration > 0, !model.trimming else { return }
                            model.seekDetail(to: Double(value.location.x / width) * duration)
                        }
                    )
                    .hoverCursor(.pointer, active: duration > 0 && !model.trimming)
                if model.trimming && duration > 0 {
                    trimOverlay(width: width, height: geo.size.height, duration: duration)
                }
            }
            .coordinateSpace(name: "scrubber")
        }
        .accessibilityElement()
        .accessibilityLabel(L10n.playbackPositionA11y)
        .accessibilityValue(Marker.format(model.detailTime))
        .accessibilityAdjustableAction { direction in
            model.skipDetail(by: direction == .increment ? 5 : -5)
        }
    }

    /// Bingkai potongan dengan dua pegangan. Menggeser pegangan ikut memindahkan posisi putar, supaya kelihatan titiknya.
    private func trimOverlay(width: CGFloat, height: CGFloat, duration: Double) -> some View {
        let from = CGFloat(model.trimStart / duration) * width
        let to = CGFloat(model.trimEnd / duration) * width
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.55).frame(width: max(from, 0), height: height).allowsHitTesting(false)
            Color.black.opacity(0.55).frame(width: max(width - to, 0), height: height).offset(x: to).allowsHitTesting(false)
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.white, lineWidth: 2)
                .frame(width: max(to - from, 12), height: height)
                .offset(x: from)
                .allowsHitTesting(false)
            trimHandle(L10n.trimStartLabel, height: height).offset(x: from - 6)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("scrubber")).onChanged { value in
                    let time = Double(value.location.x / width) * duration
                    model.trimStart = min(max(time, 0), max(model.trimEnd - 1, 0))
                    model.seekDetail(to: model.trimStart)
                })
            trimHandle(L10n.trimEndLabel, height: height).offset(x: to - 12)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("scrubber")).onChanged { value in
                    let time = Double(value.location.x / width) * duration
                    model.trimEnd = max(min(time, duration), min(model.trimStart + 1, duration))
                    model.seekDetail(to: model.trimEnd)
                })
        }
    }

    private func trimHandle(_ label: String, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(Color.white)
            .frame(width: 10, height: height)
            .overlay(RoundedRectangle(cornerRadius: 1).fill(Color.black.opacity(0.45)).frame(width: 2, height: 16))
            .frame(width: 18, height: height)
            .contentShape(Rectangle())
            .hoverCursor(.slideX)
            .tip(label)
    }

    // MARK: Tombol

    private var transport: some View {
        ZStack {
            HStack(spacing: 8) {
                PanelPill(title: L10n.detailTranscriptTab, icon: "text.alignleft",
                          on: model.detailTab == .transkrip, height: 36) {
                    model.detailTab = model.detailTab == .transkrip ? .putar : .transkrip
                }
                Spacer(minLength: 0)
                Button { model.cycleDetailRate() } label: {
                    Text(model.detailRate == 1.0 ? "1×" : model.detailRate == 1.5 ? "1.5×" : "2×")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .frame(width: 50, height: 36)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(L10n.playbackSpeedA11y(model.detailRate))
                .tip(L10n.playbackSpeedHelp)
                RoundIconButton(icon: model.detailMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                label: model.detailMuted ? L10n.playerMutedHelp : L10n.playerMuteHelp,
                                on: model.detailMuted, size: 36) { model.toggleDetailMute() }
            }
            HStack(spacing: 12) {
                RoundIconButton(icon: "gobackward.5", label: L10n.skipBackwardA11y, size: 40) { model.skipDetail(by: -5) }
                Button { model.toggleDetailPlay() } label: {
                    Image(systemName: model.detailPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.black)
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(Color.white))
                        .contentShape(Circle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(L10n.playbackAccessibility(model.detailPlaying))
                RoundIconButton(icon: "goforward.5", label: L10n.skipForwardA11y, size: 40) { model.skipDetail(by: 5) }
            }
            .disabled(model.detailDuration <= 0)
        }
        .frame(height: 48)
    }

    private var trimRow: some View {
        HStack(spacing: 8) {
            Text(L10n.newDuration(Marker.format(max(model.trimEnd - model.trimStart, 0))))
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
            Spacer(minLength: 0)
            if model.trimBusy {
                ProgressView().controlSize(.small)
            } else {
                PanelPill(title: L10n.replaceOriginal) { model.saveTrim(replace: true) }
                    .tip(L10n.replaceOriginalHelp)
                PanelPill(title: L10n.saveTrimCopy, on: true) { model.saveTrim(replace: false) }
            }
        }
        .padding(.leading, 4)
        .frame(height: 48)
    }

    private var markersRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.detailMarkers) { marker in
                    Button { model.jump(to: marker) } label: {
                        HStack(spacing: 5) {
                            FlagMarkerIcon(size: 10)
                            Text(marker.timeText).font(.system(size: 11, weight: .semibold).monospacedDigit())
                            if let label = marker.label { Text(label).font(.system(size: 11)) }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.notch)
                }
            }
        }
    }

    // MARK: Transkrip

    private var transcriptArea: some View {
        let job = model.transcriptJobs[file.url]
        let transcript = model.detailTranscript
        return VStack(spacing: 8) {
            if let job {
                transcriptStatus(job).frame(maxWidth: .infinity).frame(height: 170)
            } else if let transcript, !transcript.segments.isEmpty {
                let query = transcriptQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                let shown = query.isEmpty ? transcript.segments
                    : transcript.segments.filter { $0.text.localizedCaseInsensitiveContains(query) }
                let active = transcript.segments.last { $0.start <= model.detailTime + 0.05 }?.start
                if shown.isEmpty {
                    Text(L10n.noMatchingSegments)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.62))
                        .frame(maxWidth: .infinity).frame(height: 170)
                } else {
                    transcriptLines(shown, active: active, searching: !query.isEmpty).frame(height: 170)
                }
                transcriptFooter
            } else {
                transcriptPrompt(empty: transcript != nil).frame(maxWidth: .infinity).frame(height: 170)
            }
        }
    }

    /// Baris bergaya lirik: yang sedang diucapkan putih dan lebih besar, makin jauh makin redup.
    private func transcriptLines(_ segments: [TranscriptSegment], active: Double?, searching: Bool) -> some View {
        let current = active.flatMap { target in segments.firstIndex { $0.start == target } }
        return ScrollViewReader { proxy in
            RoundedScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                        let on = index == current
                        Button { model.playDetail(from: segment.start) } label: {
                            Text(segment.text)
                                .font(.system(size: on ? 16 : 14, weight: on ? .bold : .medium))
                                .foregroundColor(.white.opacity(lineOpacity(index, current: current, searching: searching)))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 24).padding(.vertical, 4)
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.notch)
                        .tip(Marker.format(segment.start))
                        .id(index)
                    }
                }
                .padding(.vertical, 60)
                .animation(.easeOut(duration: 0.2), value: current)
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2),
                                         .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
            .onChange(of: current) { _, index in
                guard model.detailPlaying, let index else { return }
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(index, anchor: .center) }
            }
        }
    }

    private func lineOpacity(_ index: Int, current: Int?, searching: Bool) -> Double {
        if searching { return 0.9 }
        guard let current else { return 0.62 }
        switch abs(index - current) {
        case 0: return 1
        case 1: return 0.62
        default: return 0.48
        }
    }

    private var transcriptFooter: some View {
        HStack(spacing: 8) {
            if confirmRedo {
                Text(L10n.redoConfirmPrompt).font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                PanelPill(title: L10n.cancel, height: 32) { confirmRedo = false }
                PanelPill(title: L10n.redoTitle, on: true, height: 32) {
                    confirmRedo = false
                    model.startTranscript(file.url)
                }
                .tip(L10n.redoConfirmHelp)
            } else {
                SearchField(placeholder: L10n.searchTranscriptPlaceholder, text: $transcriptQuery,
                            clearLabel: L10n.clearTranscriptSearchA11y, height: 32)
                PanelPill(title: L10n.redoTitle, icon: "arrow.clockwise", height: 32) { confirmRedo = true }
            }
        }
        .animation(.easeOut(duration: 0.15), value: confirmRedo)
    }

    private func transcriptStatus(_ job: TranscriptJob) -> some View {
        VStack(spacing: 11) {
            switch job {
            case .queued:
                Image(systemName: "clock").font(.system(size: 20)).foregroundColor(.white.opacity(0.6))
                transcriptNote(L10n.transcriptQueuedTitle, L10n.transcriptQueuedDetail(RecorderModel.maxTranscripts))
            case .downloading(let progress):
                progressBar(progress)
                transcriptNote(L10n.transcriptDownloadingTitle(Int(progress * 100)), L10n.transcriptDownloadingDetail)
            case .preparing:
                ProgressView().controlSize(.small)
                transcriptNote(L10n.transcriptPreparingTitle, L10n.transcriptPreparingDetail)
            case .running(let progress):
                progressBar(progress)
                transcriptNote(L10n.transcriptRunningTitle(Int(progress * 100)), L10n.transcriptRunningDetail)
            case .failed(let reason):
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20)).foregroundColor(.white.opacity(0.85))
                transcriptNote(L10n.transcriptFailedTitle, reason)
            }
            if job.isFailed {
                PanelPill(title: L10n.retryTitle, height: 34) { model.startTranscript(file.url) }
            } else {
                PanelPill(title: L10n.cancel, height: 34) { model.cancelTranscript(file.url) }
            }
        }
    }

    private func progressBar(_ progress: Double) -> some View {
        ProgressView(value: min(max(progress, 0), 1))
            .progressViewStyle(.linear)
            .tint(.white)
            .frame(width: 220)
    }

    private func transcriptPrompt(empty: Bool) -> some View {
        VStack(spacing: 11) {
            transcriptNote(empty ? L10n.noSpeechDetectedTitle : L10n.noTranscriptTitle,
                           empty ? L10n.noSpeechDetectedDetail : L10n.noTranscriptDetail)
            PanelPill(title: empty ? L10n.retryTitle : L10n.createTranscriptButton, on: true, height: 34) {
                model.startTranscript(file.url)
            }
        }
    }

    private func transcriptNote(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(detail)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.62))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 400)
        }
    }
}
