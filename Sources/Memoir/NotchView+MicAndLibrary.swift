import AVFoundation
import SwiftUI

extension NotchView {
    // MARK: - Bilah bawah Online: mic, Video/Audio, rekam

    var onlineRail: some View {
        HStack(spacing: 8) {
            onlineMicCapsule
            CapsuleSegment(options: [false, true], selection: $model.audioOnly) {
                $0 ? L10n.filterAudio : L10n.filterVideo
            }
            if model.onlineMic {
                if model.micPermission == .authorized {
                    // Suara mic Anda, supaya kelihatan masuk sebelum mulai merekam.
                    // Halaman Online & Offline selalu ada berdampingan: hanya yang tampil yang digambar.
                    TapeView(tape: model.previewTape, solo: true,
                             active: model.isMicPreviewActive && model.mode == .tab, fps: 30)
                        .frame(maxWidth: 120)
                        .frame(height: 26)
                } else {
                    micPermissionButton
                }
            }
            Spacer(minLength: 0)
            HomeRecordButton(height: 40) { model.start() }
                .disabled(model.selectedSource == nil)
                .opacity(model.selectedSource == nil ? 0.4 : 1)
        }
        .frame(height: 40)
    }

    /// Nyala/mati mic, dan nama mic sebagai dropdown saat menyala.
    private var onlineMicCapsule: some View {
        HStack(spacing: 0) {
            RoundIconButton(icon: model.onlineMic ? "mic.fill" : "mic.slash",
                            label: model.onlineMic ? L10n.onlineMicOnHelp : L10n.onlineMicOffHelp,
                            on: model.onlineMic, size: 40) { model.onlineMic.toggle() }
            if model.onlineMic { onlineMicMenu }
        }
        .background(Capsule().fill(Color.white.opacity(0.085)))
        .animation(.easeOut(duration: 0.18), value: model.onlineMic)
    }

    private var onlineMicMenu: some View {
        Menu {
            Picker("", selection: Binding(
                get: { model.onlineMicID ?? "" },
                set: { model.onlineMicID = $0.isEmpty ? nil : $0 }
            )) {
                Text(L10n.systemDefaultMic).tag("")
                ForEach(model.mics) { mic in
                    Text(mic.name).tag(mic.id)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(model.onlineMicName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .frame(maxWidth: 130, alignment: .leading)
                // Ruang untuk panah dropdown (digambar di luar label, lihat overlay di bawah).
                .padding(.leading, 9).padding(.trailing, 30)
                .frame(height: 40)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .hoverCursor(.pointer)
        .fixedSize()
        .overlay(alignment: .trailing) {
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.white.opacity(0.8))
                .padding(.trailing, 13)
                .allowsHitTesting(false)
        }
        .tip(L10n.onlineMicPickerHelp)
    }

    @ViewBuilder
    private var micPermissionButton: some View {
        if model.micPermission == .notDetermined {
            PanelPill(title: L10n.enableButton, icon: "mic") { model.requestMicPermissionForPreview() }
        } else {
            PanelPill(title: L10n.openSettingsButton, icon: "exclamationmark.triangle") { model.openMicPrivacySettings() }
                .tip(L10n.micPermissionInactive)
        }
    }

    // MARK: - Offline

    var offlinePage: some View {
        VStack(alignment: .leading, spacing: 8) {
            offlineTape
            micRows
            offlineRail.padding(.top, 4)
        }
    }

    private var offlineTape: some View {
        Group {
            if model.micPermission == .authorized {
                TapeView(tape: model.previewTape, solo: true,
                         active: model.isMicPreviewActive && model.mode == .voiceMemo)
                    .frame(height: 70)
                    .accessibilityHidden(false)
                    .accessibilityLabel(L10n.meterLevelA11y)
            } else {
                HStack(spacing: 12) {
                    Text(model.micPermission == .notDetermined ? L10n.micTestPrompt : L10n.micPermissionInactive)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.7))
                    micPermissionButton
                }
                .frame(maxWidth: .infinity)
                .frame(height: 70)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .homeCard()
    }

    @ViewBuilder
    private var micRows: some View {
        if model.mics.isEmpty {
            Text(L10n.noMicrophonesFound)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.62))
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .choiceCard(selected: false, radius: 16)
        } else if model.mics.count > 4 {
            RoundedScrollView { micList }.frame(height: model.micListHeight)
        } else {
            micList
        }
    }

    private var micList: some View {
        VStack(spacing: 5) {
            ForEach(model.mics) { mic in micRow(mic) }
        }
    }

    private func micRow(_ mic: MicDevice) -> some View {
        let on = model.selectedMicIDs.contains(mic.id)
        let monitored = mic.id == model.targetPreviewMicID
        return HStack(spacing: 12) {
            Button { model.toggleMic(mic.id) } label: {
                HStack(spacing: 11) {
                    ZStack {
                        Circle().fill(Color.white.opacity(on ? 1 : 0))
                        Circle().strokeBorder(Color.white.opacity(on ? 1 : 0.4), lineWidth: 1.5)
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.black)
                            .opacity(on ? 1 : 0)
                    }
                    .frame(width: 20, height: 20)
                    Image(systemName: mic.icon)
                        .font(.system(size: 12))
                        .frame(width: 18)
                    Text(mic.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if mic.isDefault {
                        Text(L10n.defaultBadge)
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.62))
                    }
                    Spacer(minLength: 0)
                }
                .foregroundColor(.white.opacity(on ? 1 : 0.75))
                .frame(height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .accessibilityAddTraits(on ? .isSelected : [])
            if on {
                MicVolumeSlider(mic: mic,
                                level: monitored && model.isMicPreviewActive && model.mode == .voiceMemo ? model.micPreviewLevel : nil,
                                systemVolume: monitored ? model.micInputVolume : nil)
                    .frame(width: 156)
                    .transition(.opacity)
            }
        }
        .padding(.leading, 14).padding(.trailing, 16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.085)))
        .animation(.easeOut(duration: 0.15), value: on)
    }

    private var offlineRail: some View {
        HStack(spacing: 8) {
            if model.selectedMicIDs.count > 1 {
                CapsuleSegment(options: MemoOutput.allCases, selection: $model.memoOutput) { $0.title }
            }
            if model.selectedMicIDs != model.mics.filter(\.isDefault).map(\.id) {
                RoundIconButton(icon: "arrow.counterclockwise", label: L10n.resetMicHelp, size: 40) { model.resetMics() }
            }
            Spacer(minLength: 0)
            HomeRecordButton(height: 40) { model.start() }
        }
        .frame(height: 40)
    }
}

/// Volume input satu mic: batang menyala = suara yang masuk, garis putih = volumenya. Geser untuk mengubah.
private struct MicVolumeSlider: View {
    let mic: MicDevice
    /// nil = mic ini tidak sedang dipantau, jadi hanya volumenya yang digambar.
    let level: AudioLevel?
    /// Volume terbaru dari System Settings (hanya untuk mic yang dipantau).
    let systemVolume: Float?
    @State private var volume: Float = 0
    @State private var canSet = false

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: level == nil)) { ctx in
                Canvas { gc, size in
                    _ = ctx.date
                    let count = 31
                    let step = size.width / CGFloat(count)
                    let lit = Int((min(max(level?.value ?? 0, 0), 1) * Float(count)).rounded())
                    for index in 0..<count {
                        var bar = Path()
                        let x = step * (CGFloat(index) + 0.5)
                        bar.move(to: CGPoint(x: x, y: size.height / 2 - 4))
                        bar.addLine(to: CGPoint(x: x, y: size.height / 2 + 4))
                        gc.stroke(bar, with: .color(.white.opacity(index < lit ? 1 : 0.24)),
                                  style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    }
                    let knob = CGRect(x: CGFloat(volume) * (size.width - 4), y: size.height / 2 - 10, width: 4, height: 20)
                    gc.fill(Path(roundedRect: knob, cornerRadius: 2), with: .color(.white.opacity(canSet ? 1 : 0.4)))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    guard canSet, geo.size.width > 0 else { return }
                    apply(Float(value.location.x / geo.size.width))
                }
            )
            .hoverCursor(.slideX, active: canSet)
        }
        .frame(height: 28)
        .onAppear(perform: load)
        .onChange(of: mic.id) { load() }
        .onChange(of: systemVolume) { _, next in
            if let next, next > 0 { volume = next }
        }
        .tip(canSet ? L10n.volumeHelpSupported : L10n.volumeHelpUnsupported)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(L10n.volumeA11y): \(mic.name)")
        .accessibilityValue("\(Int((volume * 100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            guard canSet else { return }
            apply(volume + (direction == .increment ? 0.05 : -0.05))
        }
    }

    private func load() {
        let state = AudioDevices.inputVolumeState(uid: mic.id)
        volume = state?.volume ?? 0
        canSet = state?.canSet ?? false
    }

    private func apply(_ value: Float) {
        volume = min(max(value, 0), 1)
        AudioDevices.setInputVolume(volume, uid: mic.id)
    }
}

// MARK: - Rekaman

extension RecordingFile {
    /// Judul tanpa cap waktu di depannya: "2026-12-24 09.30.11 · Rapat" -> "Rapat". Tanpa judul, dipakai apa adanya.
    var displayTitle: String { Self.stripStamp(title) }

    static func stripStamp(_ title: String) -> String {
        guard let separator = title.range(of: " · ") else { return title }
        let stamp = title[..<separator.lowerBound]
        guard stamp.count == 19, stamp.allSatisfy({ $0.isNumber || "-. ".contains($0) }) else { return title }
        let rest = title[separator.upperBound...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? title : rest
    }

    /// "24 Des, 09.30 · 42:10"
    var shortMeta: String {
        let day = (L10n.isIndonesian ? Self.dateID : Self.dateEN).string(from: date)
        guard let duration else { return day }
        return day + " · " + Self.clock(duration)
    }

    static func clock(_ seconds: Double) -> String {
        let t = Int(seconds.rounded())
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
                         : String(format: "%d:%02d", t / 60, t % 60)
    }

    private static let dateID: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "id_ID")
        f.dateFormat = "d MMM, HH.mm"
        return f
    }()

    private static let dateEN: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "MMM d, HH:mm"
        return f
    }()
}

/// Halaman Rekaman: kartu 3 kolom dengan gelombang suaranya, atau detail satu rekaman bila dibuka.
struct LibraryPanel: View {
    @ObservedObject var model: RecorderModel
    @State private var menuURL: URL?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        if let file = model.openedRecording {
            RecordingDetailView(model: model, file: file)
                .id(file.url)
                .transition(.opacity)
        } else {
            list.transition(.opacity)
        }
    }

    private var list: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                SearchField(placeholder: L10n.searchRecordingsPlaceholder, text: $model.librarySearch,
                            clearLabel: L10n.clearSearchRecordingsA11y)
                CapsuleSegment(options: LibraryFilter.allCases, selection: $model.libraryFilter, height: 34) { $0.title }
                RoundIconButton(icon: "folder", label: L10n.openFolderHelp) { model.openFolder() }
            }
            RoundedScrollView {
                if model.filteredLibrary.isEmpty {
                    Text(!model.librarySearch.isEmpty ? L10n.noMatchingRecordings
                         : L10n.noFilteredRecordings(model.libraryFilter))
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.62))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 100)
                }
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(model.filteredLibrary) { file in
                        RecordingCard(model: model, file: file, menuURL: $menuURL)
                    }
                }
                .animation(.easeOut(duration: 0.18), value: model.libraryFilter)
                .animation(.easeOut(duration: 0.18), value: model.library)
            }
            // Dua baris penuh dan sepotong baris ketiga, tanda daftarnya masih berlanjut.
            .frame(height: 298)
        }
    }
}

private struct RecordingCard: View {
    @ObservedObject var model: RecorderModel
    let file: RecordingFile
    @Binding var menuURL: URL?
    @State private var peaks: [Float]?
    @State private var markers: [Marker] = []
    @State private var confirmingDelete = false
    @State private var hovered = false

    private var showsMenu: Bool { menuURL == file.url }
    private var playing: Bool { model.playingURL == file.url }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.displayTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(file.shortMeta)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.62))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                playButton
            }
            Spacer(minLength: 4)
            if showsMenu {
                menu.transition(.opacity)
            } else {
                WaveformView(peaks: peaks, progress: playing ? model.playProgress : nil, marks: marks)
                    .frame(height: 32)
                Spacer(minLength: 4)
                footer
            }
        }
        .padding(.horizontal, 13).padding(.top, 11).padding(.bottom, 7)
        .frame(height: 126, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Color.white.opacity(playing ? 0.13 : (hovered ? 0.115 : 0.085))))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        // Bukan Button: Button menelan gerakan seret, padahal kartu ini bisa diseret ke aplikasi lain.
        .onTapGesture { open() }
        .onHover { hovered = $0 }
        .hoverCursor(.pointer)
        .animation(.easeOut(duration: 0.14), value: hovered)
        .onDrag {
            model.isDraggingRecording = true
            return NSItemProvider(object: file.url as NSURL)
        }
        .tip("\(file.title)\n\(L10n.openDetailsDragHelp)")
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.openDetailsA11y(file.title))
        .accessibilityAction { open() }
        .animation(.easeOut(duration: 0.15), value: showsMenu)
        .animation(.easeOut(duration: 0.15), value: confirmingDelete)
        .onChange(of: showsMenu) { _, shown in if !shown { confirmingDelete = false } }
        .task(id: file.url, priority: .utility) {
            markers = file.markerCount > 0 ? MarkerStore.load(for: file.url) : []
            let loaded = await WaveformLoader.shared.peaks(for: file.url)
            if !Task.isCancelled { peaks = loaded }
        }
    }

    private var marks: [Double] {
        guard let duration = file.duration, duration > 0 else { return [] }
        return markers.map { $0.time / duration }
    }

    private func open() {
        model.detailTab = file.hasTranscript ? .transkrip : .putar
        model.openedRecording = file
    }

    /// Audio diputar langsung di kartu; video dibuka di detail karena perlu gambarnya.
    private var playButton: some View {
        Button { if file.isAudio { model.togglePlay(file) } else { open() } } label: {
            Image(systemName: playing ? "stop.fill" : (file.isAudio ? "play.fill" : "film"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(playing ? .black : .white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(playing ? 0.9 : 0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .accessibilityLabel(file.isAudio ? (playing ? L10n.stopPlaybackA11y : L10n.play) : L10n.openVideo)
        .tip(file.isAudio ? (playing ? L10n.stop : L10n.play) : L10n.openVideo)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            transcriptButton
            Spacer(minLength: 0)
            Button { menuURL = file.url } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 30, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .padding(.trailing, -7)
            .accessibilityLabel(L10n.moreTools)
            .tip(L10n.moreTools)
        }
        .frame(height: 24)
    }

    private var transcriptButton: some View {
        let job = model.transcriptJobs[file.url]
        let supported = RecorderModel.isPlayable(file.url)
        return Button { model.transcriptTapped(file) } label: {
            HStack(spacing: 5) {
                if job != nil { TranscriptBadge(job: job, done: false) }
                Text(statusText(job, supported: supported))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundColor(.white.opacity(file.hasTranscript || job != nil ? 0.9 : 0.62))
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .disabled(!supported)
        .tip(Self.transcriptHelp(job, done: file.hasTranscript, supported: supported))
    }

    private func statusText(_ job: TranscriptJob?, supported: Bool) -> String {
        guard supported else { return file.url.pathExtension.uppercased() }
        guard let job else { return file.hasTranscript ? L10n.openTranscript : L10n.createTranscriptButton }
        if job.isFailed { return L10n.retryTitle }
        if case .queued = job { return L10n.transcriptQueuedTitle }
        return job.percent.map { L10n.homeTranscribing($0) } ?? L10n.transcriptPreparingTitle
    }

    private var menu: some View {
        HStack(spacing: 8) {
            if confirmingDelete {
                PanelPill(title: L10n.cancel, height: 34) { confirmingDelete = false }
                Button {
                    menuURL = nil
                    model.delete(file)
                } label: {
                    Text(L10n.delete)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Capsule().fill(Color.red.opacity(0.75)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.notch)
                .tip(L10n.moveToTrashHelp)
            } else {
                RoundIconButton(icon: "square.and.arrow.up", label: L10n.airDropHelp) {
                    menuURL = nil
                    model.airDrop(file)
                }
                RoundIconButton(icon: "folder", label: L10n.revealInFinder) {
                    menuURL = nil
                    model.reveal(file)
                }
                RoundIconButton(icon: "trash", label: L10n.deleteMoveToTrashHelp) { confirmingDelete = true }
                Spacer(minLength: 0)
                RoundIconButton(icon: "xmark", label: L10n.closeMore) { menuURL = nil }
            }
        }
        .frame(height: 34)
        .padding(.bottom, 6)
    }

    private static func transcriptHelp(_ job: TranscriptJob?, done: Bool, supported: Bool) -> String {
        guard supported else { return L10n.transcriptUnsupported }
        guard let job else { return done ? L10n.openTranscript : L10n.createTranscriptHint }
        switch job {
        case .queued: return L10n.transcriptQueuedHelp
        case .downloading(let progress): return L10n.transcriptDownloadingHelp(Int(progress * 100))
        case .preparing: return L10n.transcriptPreparingHelp
        case .running(let progress): return L10n.transcriptRunningHelp(Int(progress * 100))
        case .failed(let reason): return L10n.transcriptFailedHelp(reason)
        }
    }
}
