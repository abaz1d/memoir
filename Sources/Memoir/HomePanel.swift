import AVFoundation
import SwiftUI

extension RecorderModel {
    // MARK: - Beranda

    /// Segarkan isi Beranda. Mic tidak dinyalakan di sini: indikator oranye macOS hanya muncul saat benar-benar dipakai.
    func refreshHome() {
        guard phase == .idle else { return }
        refreshSources()
        refreshMics(syncPreview: false)
        loadLatestRecording()
    }

    /// Hanya mencari berkas terbaru, tanpa memuat seluruh daftar rekaman.
    func loadLatestRecording() {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: Self.recordingsDir,
                                                                 includingPropertiesForKeys: Array(keys),
                                                                 options: [.skipsHiddenFiles])) ?? []
        let files = urls.compactMap { url -> (url: URL, date: Date, size: Int)? in
            guard Self.recordingExtensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return nil }
            return (url, values.contentModificationDate ?? .distantPast, values.fileSize ?? 0)
        }
        recordingCount = files.count
        guard let newest = files.max(by: { $0.date < $1.date }) else {
            latestRecording = nil
            return
        }
        // Durasi yang sudah terbaca dipakai lagi supaya kartunya tidak berkedip.
        let known = latestRecording?.url == newest.url ? latestRecording?.duration : nil
        latestRecording = RecordingFile(url: newest.url, date: newest.date, size: Int64(newest.size), duration: known,
                                        markerCount: MarkerStore.count(for: newest.url),
                                        hasTranscript: TranscriptStore.exists(for: newest.url))
        guard known == nil, Self.isPlayable(newest.url) else { return }
        Task {
            guard let time = try? await AVURLAsset(url: newest.url).load(.duration), time.seconds.isFinite,
                  latestRecording?.url == newest.url else { return }
            latestRecording?.duration = time.seconds
        }
    }

    static let recordingExtensions: Set<String> = ["m4a", "mp4", "mov", "webm", "mp3", "wav", "aac"]

    func startFromHome(_ mode: RecordingMode) {
        self.mode = mode
        start()
    }

    func openLatestRecording() {
        guard let file = latestRecording else { return }
        showingLibrary = true
        detailTab = file.hasTranscript ? .transkrip : .putar
        openedRecording = file
    }

    /// Klik ikon aplikasi di Beranda: yang punya jendela/tab dibuka dulu di halaman Online.
    func pickFromHome(_ app: AppItem) {
        if hasChildren(app) {
            selectDockTab(.online)
            pickerTab = .apps
            openedApp = app.id
        } else {
            selectedSource = .app(app.id)
        }
    }

    /// Judul dan jenis sumber, untuk kartu Beranda dan panel saat merekam.
    func sourceSummary(_ source: SourceID?) -> (title: String, kind: String)? {
        guard let source else { return nil }
        let title = contextTitle(for: source)
        switch source {
        case .display(let id):
            return (displays.first { $0.id == id }?.name ?? L10n.displaysTab, L10n.displaysTab)
        case .app: return (title ?? L10n.homeKindApp, L10n.homeKindApp)
        case .window: return (title ?? L10n.singleWindowHeader, L10n.singleWindowHeader)
        case .tab: return (title ?? L10n.homeKindTab, L10n.homeKindTab)
        }
    }

    /// Gambar sumber terpilih. Tab dan jendela yang belum punya gambar sendiri memakai gambar aplikasinya.
    var selectedSourceImage: NSImage? {
        guard let source = selectedSource else { return nil }
        if let image = thumbnail(source) { return image }
        switch source {
        case .window(let wid):
            return apps.first { $0.windows.contains { $0.id == wid } }.flatMap { thumbnail(.app($0.id)) }
        case .tab(let bundle, _):
            return apps.first { $0.bundleID == bundle || tabSource(for: $0)?.key == bundle }
                .flatMap { thumbnail(.app($0.id)) }
        case .app, .display:
            return nil
        }
    }

    /// Pekerjaan transkrip paling maju beserta berkasnya.
    var leadingTranscript: (url: URL, job: TranscriptJob)? {
        guard let job = collapsedTranscript,
              let url = transcriptJobs.first(where: { $0.value == job })?.key else { return nil }
        return (url, job)
    }
}

/// Beranda: kartu-kartu untuk mulai merekam dan melihat rekaman terakhir tanpa pindah halaman.
struct HomePanel: View {
    @ObservedObject var model: RecorderModel
    @State private var latestPeaks: [Float]?
    private static let gap: CGFloat = 10
    private static let rowHeight: CGFloat = 134

    var body: some View {
        VStack(spacing: Self.gap) {
            HStack(spacing: Self.gap) {
                sourceCard.frame(width: 352)
                offlineCard
                ForEach(volumeMics) { mic in
                    MicVolumeBar(mic: mic).frame(width: 60)
                }
            }
            .frame(height: Self.rowHeight)

            HStack(spacing: Self.gap) {
                latestCard
                activityCard.frame(width: 236)
            }
            .frame(height: 74)
        }
        .onAppear { model.refreshHome() }
    }

    private var volumeMics: [MicDevice] {
        Array(model.selectedMicIDs.compactMap { id in model.mics.first { $0.id == id } }.prefix(2))
    }

    // MARK: Sumber online

    private var sourceCard: some View {
        let summary = model.sourceSummary(model.selectedSource)
        return HStack(spacing: 14) {
            Button { open(.online) } label: {
                ZStack {
                    Color.white.opacity(0.06)
                    if let image = model.selectedSourceImage {
                        Image(nsImage: image).resizable().interpolation(.medium).aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "rectangle.on.rectangle")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundColor(.white.opacity(0.55))
                    }
                }
                .frame(width: 166, height: 110)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .accessibilityLabel(L10n.homePickSource)
            .tip(L10n.homePickSource)

            VStack(alignment: .leading, spacing: 2) {
                if let summary {
                    Text(summary.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                    Text(summary.kind)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.62))
                    Spacer(minLength: 6)
                    HStack(spacing: 6) {
                        HomeRecordButton { model.startFromHome(.tab) }
                        onlineMicToggle
                    }
                } else {
                    Text(L10n.homePickSource)
                        .font(.system(size: 13, weight: .semibold))
                    Text(L10n.homePickSourceHint)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    quickApps
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(12)
        .homeCard()
        .modifier(HomeCardTap(label: L10n.homePickSource) { open(.online) })
    }

    /// Pindah halaman dari kartu, dengan animasi yang sama seperti lewat dock.
    private func open(_ tab: DockTab) {
        withAnimation(Motion.spring) { model.selectDockTab(tab) }
    }

    private var quickApps: some View {
        HStack(spacing: 5) {
            ForEach(model.apps.prefix(4)) { app in
                Button { model.pickFromHome(app) } label: {
                    Group {
                        if let icon = app.icon {
                            Image(nsImage: icon).resizable().interpolation(.high)
                        } else {
                            Image(systemName: "app").font(.system(size: 18))
                        }
                    }
                    .frame(width: 26, height: 26)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(app.name)
                .tip(app.name)
            }
        }
    }

    private var onlineMicToggle: some View {
        Button { model.onlineMic.toggle() } label: {
            Image(systemName: model.onlineMic ? "mic.fill" : "mic.slash")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(model.onlineMic ? .black : .white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(model.onlineMic ? 0.9 : 0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .accessibilityLabel(model.onlineMic ? L10n.onlineMicOnA11y : L10n.onlineMicOffA11y)
        .tip(model.onlineMic ? L10n.onlineMicOnHelp : L10n.onlineMicOffHelp)
    }

    // MARK: Offline

    private var offlineCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.homeOfflineTitle).font(.system(size: 13, weight: .semibold))
                    Text(L10n.selectedCount(volumeMicCount))
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.62))
                }
                Spacer(minLength: 6)
                Button { model.startFromHome(.voiceMemo) } label: {
                    Circle().fill(Color.red)
                        .frame(width: 12, height: 12)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                        .contentShape(Circle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(L10n.homeRecordOffline)
                .tip(L10n.homeRecordOffline)
            }
            Spacer(minLength: 6)
            Button { open(.offline) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(volumeMics) { mic in
                        HStack(spacing: 7) {
                            Image(systemName: mic.icon)
                                .font(.system(size: 11))
                                .frame(width: 16)
                            Text(mic.name)
                                .font(.system(size: 12))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundColor(.white.opacity(0.85))
                    }
                    if volumeMics.isEmpty {
                        Text(L10n.noMicrophonesFound)
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.62))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .tip(L10n.homeChooseMics)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .homeCard()
        .modifier(HomeCardTap(label: L10n.homeChooseMics) { open(.offline) })
    }

    private var volumeMicCount: Int { model.selectedMicIDs.count }

    // MARK: Rekaman terakhir & transkrip

    @ViewBuilder
    private var latestCard: some View {
        if let file = model.latestRecording {
            Button { model.openLatestRecording() } label: {
                HStack(spacing: 14) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 14))
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                    VStack(alignment: .leading, spacing: 2) {
                        MarqueeText(text: file.displayTitle, font: .system(size: 13, weight: .semibold), color: .white)
                        HStack(spacing: 6) {
                            Text(file.shortMeta).lineLimit(1)
                            if file.markerCount > 0 {
                                FlagMarkerIcon(size: 10)
                                Text("\(file.markerCount)")
                            }
                        }
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.62))
                    }
                    WaveformView(peaks: latestPeaks)
                        .frame(width: 160, height: 36)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .homeCard()
                .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .task(id: file.url, priority: .utility) {
                latestPeaks = await WaveformLoader.shared.peaks(for: file.url)
            }
            .accessibilityLabel(L10n.homeOpenLatest)
            .tip(L10n.homeOpenLatest)
        } else {
            Text(L10n.noFilteredRecordings(.semua))
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.62))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .homeCard()
        }
    }

    private var activityCard: some View {
        Button { open(.library) } label: {
            HStack(spacing: 13) {
                if let leading = model.leadingTranscript {
                    HomeRing(progress: Double(leading.job.percent ?? 4) / 100)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(leading.job.percent.map { L10n.homeTranscribing($0) } ?? L10n.transcriptPreparingTitle)
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .lineLimit(1)
                        Text(Self.shortName(leading.url))
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.62))
                            .lineLimit(1)
                    }
                } else {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.homeAllRecordings).font(.system(size: 13, weight: .semibold))
                        Text(L10n.homeRecordingCount(model.recordingCount))
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.62))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .homeCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
    }

    private static func shortName(_ url: URL) -> String {
        RecordingFile(url: url, date: .distantPast, size: 0).displayTitle
    }
}

extension View {
    /// Kartu besar gaya bento (Beranda & panel saat merekam): sudut 22, abu gelap di atas hitam.
    func homeCard() -> some View { surface(17, fill: 0.045) }
}

/// Seluruh kartu bisa diklik; tombol di dalamnya (rekam, mic, ikon aplikasi) tetap didahulukan.
private struct HomeCardTap: ViewModifier {
    let label: String
    let action: () -> Void
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.white.opacity(hovered ? 0.045 : 0))
                .allowsHitTesting(false))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .onTapGesture(perform: action)
            .onHover { hovered = $0 }
            .hoverCursor(.pointer)
            .animation(.easeOut(duration: 0.14), value: hovered)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
            .accessibilityAction(.default, action)
    }
}

/// Tombol rekam putih dengan titik merah; satu-satunya warna di panel.
struct HomeRecordButton: View {
    var height: CGFloat = 34
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle().fill(Color.red).frame(width: 10, height: 10)
                Text(L10n.homeRecord).font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(.black)
            .padding(.leading, 13).padding(.trailing, 16)
            .frame(height: height)
            .background(Capsule().fill(Color.white))
            .contentShape(Capsule())
        }
        .buttonStyle(.notch)
        .fixedSize()
    }
}

private struct HomeRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.16), lineWidth: 4)
            Circle().trim(from: 0, to: CGFloat(min(max(progress, 0.04), 1)))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 34, height: 34)
        .frame(width: 40, height: 40)
        .animation(.easeOut(duration: 0.3), value: progress)
        .accessibilityHidden(true)
    }
}

/// Volume input satu mic sebagai bar vertikal; geser naik-turun untuk mengubah.
/// Membaca pengaturan Core Audio saja, mic tidak ikut menyala.
private struct MicVolumeBar: View {
    let mic: MicDevice
    @State private var volume: Float = 0
    @State private var canSet = false

    var body: some View {
        VStack(spacing: 6) {
            Text("\(Int((volume * 100).rounded()))%")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundColor(.white.opacity(canSet ? 1 : 0.62))
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Color.white.opacity(0.08)
                    Color.white.opacity(canSet ? 0.9 : 0.35)
                        .frame(height: max(geo.size.height * CGFloat(volume), 0))
                    Image(systemName: mic.icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(volume > 0.28 ? .black : .white)
                        .padding(.bottom, 9)
                }
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard canSet, geo.size.height > 0 else { return }
                            set(Float(1 - value.location.y / geo.size.height))
                        }
                )
                .hoverCursor(.slideY, active: canSet)
            }
        }
        .padding(.top, 9).padding(.horizontal, 7).padding(.bottom, 7)
        .homeCard()
        .onAppear(perform: load)
        .onChange(of: mic.id) { load() }
        .tip(canSet ? "\(mic.name)\n\(L10n.volumeHelpSupported)" : "\(mic.name)\n\(L10n.volumeHelpUnsupported)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(L10n.volumeA11y): \(mic.name)")
        .accessibilityValue("\(Int((volume * 100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            guard canSet else { return }
            set(volume + (direction == .increment ? 0.05 : -0.05))
        }
    }

    private func load() {
        let state = AudioDevices.inputVolumeState(uid: mic.id)
        volume = state?.volume ?? 0
        canSet = state?.canSet ?? false
    }

    private func set(_ value: Float) {
        volume = min(max(value, 0), 1)
        AudioDevices.setInputVolume(volume, uid: mic.id)
    }
}

/// Pengaturan, tahan panel, dan tutup: di kanan atas, sejajar notch.
struct NotchTopControls: View {
    /// Lebar terbesarnya (tiga tombol).
    static let width: CGFloat = 78
    static func width(for phase: Phase) -> CGFloat {
        switch phase {
        case .idle: return width
        case .waiting, .countdown: return width - 48
        case .recording, .saving: return width - 24
        }
    }
    @ObservedObject var model: RecorderModel

    var body: some View {
        HStack(spacing: 0) {
            if model.phase == .idle {
                button("gearshape", on: false, label: L10n.settingsTitle) { model.openSettings() }
            }
            button(model.isPinned ? "pin.fill" : "pin", on: model.isPinned,
                   label: model.isPinned ? L10n.unpinA11y : L10n.pinA11y) { model.isPinned.toggle() }
            // Saat menunggu browser atau hitung mundur panel memang harus tetap terbuka.
            if model.phase != .waiting && model.phase != .countdown {
                button("chevron.up", on: false, label: L10n.closePanel) { model.onToggleNotch?() }
            }
        }
        .padding(.horizontal, 3)
        .frame(height: 24)
        .background(Capsule().fill(Color.white.opacity(0.09)))
    }

    private func button(_ icon: String, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(on ? .black : .white.opacity(0.75))
                .frame(width: 24, height: 18)
                .background(Capsule().fill(Color.white.opacity(on ? 0.9 : 0)))
                .frame(height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .accessibilityLabel(label)
        .tip(label)
    }
}
