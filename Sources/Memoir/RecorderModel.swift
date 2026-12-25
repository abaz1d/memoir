import AppKit
import AVFoundation
import ScreenCaptureKit
import ServiceManagement
import SwiftUI

struct NotchLayoutKey: Hashable {
    let phase: Phase
    let mode: RecordingMode
    let audioOnly: Bool
    let showingLibrary: Bool
    let showingMirror: Bool
    let showingHome: Bool
    let annotationOpen: Bool
    let detailOpen: Bool
    let showsPreview: Bool
    let previewLarge: Bool
    let mutedSpeech: Bool
    let hasMessage: Bool
    let micListRows: Int
    let noMics: Bool
    let multiMic: Bool
    let onlineMicRow: Bool
    let topInset: CGFloat
    let language: AppLanguage
}

/// Bentuk hitam yang sedang diserahterimakan antara panel notch dan contekan.
struct NotchHandoff: Equatable {
    let size: CGSize
    let bottomRadius: CGFloat
}

/// Buffer terpisah untuk gambar pratinjau live (hingga 30 fps) agar tidak memicu re-render seluruh NotchView.
@MainActor
final class PreviewBuffer: ObservableObject {
    @Published var image: NSImage?
}

@MainActor
final class RecorderModel: ObservableObject {
    @Published var language: AppLanguage = Prefs.raw("memoir.language", default: .system) {
        didSet {
            Prefs.set("memoir.language", language.rawValue)
            L10n.language = language
            NotificationCenter.default.post(name: .memoirLanguageChanged, object: nil)
        }
    }
    @Published var mode: RecordingMode = .tab {
        didSet {
            if mode == .tab, phase == .idle { refreshSources() }
            updateMicPreview()
        }
    }
    @Published var phase: Phase = .idle {
        didSet {
            updateMicPreview()
            if phase != .waiting { ToolbarGuide.shared.hide() }
        }
    }
    /// Online: rekam suara saja (tanpa video & tanpa PiP).
    @Published var audioOnly = Prefs.bool("memoir.audioOnly") {
        didSet { Prefs.set("memoir.audioOnly", audioOnly) }
    }
    @Published var resolution: VideoResolution = Prefs.raw("memoir.videoResolution", default: .p720) {
        didSet { Prefs.set("memoir.videoResolution", resolution.rawValue) }
    }
    /// Online: ikutkan mic Anda (selain suara sumber). Pilihan terakhir diingat.
    @Published var onlineMic = Prefs.bool("memoir.onlineMic") {
        didSet {
            Prefs.set("memoir.onlineMic", onlineMic)
            updateMicPreview()
        }
    }
    /// Online: mic pilihan (nil = ikut default sistem).
    @Published var onlineMicID: String? = Prefs.string("memoir.onlineMicID") {
        didSet {
            Prefs.set("memoir.onlineMicID", onlineMicID)
            updateMicPreview()
        }
    }
    /// Online: seberapa keras mic dibanding suara meeting di hasil akhir.
    @Published var micMixGain: MicMixGain = Prefs.raw(MixSettings.micGainKey, default: .normal) {
        didSet { Prefs.set(MixSettings.micGainKey, micMixGain.rawValue) }
    }
    /// Online: simpan suara mic juga sebagai file terpisah.
    @Published var keepMicStem = Prefs.bool(MixSettings.keepMicStemKey) {
        didSet { Prefs.set(MixSettings.keepMicStemKey, keepMicStem) }
    }

    // Beranda
    /// Halaman pertama saat notch dibuka. Rekaman, Cermin, dan Pengaturan tampil di atasnya.
    @Published var showingHome = true {
        didSet { updateMicPreview() }
    }
    @Published var latestRecording: RecordingFile?
    @Published var recordingCount = 0
    /// Pratinjau besar saat merekam video (bawaannya kecil supaya panelnya pendek).
    @Published var previewLarge = Prefs.bool("memoir.previewLarge") {
        didSet {
            Prefs.set("memoir.previewLarge", previewLarge)
            engine.setPreviewDetail(expanded: expanded, large: previewLarge)
        }
    }

    // Daftar rekaman
    @Published var showingLibrary = false {
        didSet {
            if showingLibrary {
                showingMirror = false
                reloadLibrary()
            } else {
                stopPlayback()
                librarySearch = ""
                openedRecording = nil
            }
            updateMicPreview()
        }
    }
    /// Cermin: pratinjau kamera depan. Kamera hanya menyala selama panel ini tampil.
    @Published var showingMirror = false {
        didSet {
            if showingMirror {
                mirrorOpenID &+= 1
                showingLibrary = false
            } else {
                MirrorCamera.shared.stopNow()
            }
            updateAutoPin(active: showingMirror, flag: &mirrorAutoPinned)
            updateMicPreview()
        }
    }
    var mirrorOpenID = 0
    private var mirrorAutoPinned = false

    private func updateAutoPin(active: Bool, flag: inout Bool) {
        if active {
            // Notch otomatis disematkan selama panel ini terbuka, supaya tidak menutup sendiri.
            if !isPinned {
                isPinned = true
                flag = true
            }
        } else if flag {
            // Hanya melepas pin yang dipasang otomatis; pin buatan Anda sendiri tidak disentuh.
            isPinned = false
            flag = false
        }
    }

    // Pengaturan (tersimpan)
    /// Notch Memoir ikut terlihat di rekaman Layar penuh.
    @Published var notchInRecording = Prefs.bool("memoir.notchInRecording") {
        didSet { Prefs.set("memoir.notchInRecording", notchInRecording) }
    }
    /// Jeda hitung mundur sebelum rekaman dimulai (0, 3, atau 5 detik).
    @Published var countdownDelay: CountdownDelay = Prefs.raw("memoir.countdown", default: .off) {
        didSet { Prefs.set("memoir.countdown", countdownDelay.rawValue) }
    }
    /// Sisa detik hitung mundur saat `phase == .countdown`.
    @Published var countdownRemaining = 0
    /// Mode transkrip (Akurat / Cepat); dibaca WhisperEngine saat transkrip berikutnya dimulai.
    @Published var transcriptMode: TranscriptMode = Prefs.bool("memoir.transcriptFast") ? .cepat : .akurat {
        didSet { Prefs.set("memoir.transcriptFast", transcriptMode == .cepat) }
    }
    /// Peringatan "bicara tapi mic masih mute".
    @Published var mutedAlert = Prefs.bool("memoir.mutedAlert", default: true) {
        didSet {
            Prefs.set("memoir.mutedAlert", mutedAlert)
            if !mutedAlert { mutedSpeech = false }
        }
    }
    @Published var shortcutsEnabled = Prefs.bool("memoir.shortcuts", default: true) {
        didSet {
            Prefs.set("memoir.shortcuts", shortcutsEnabled)
            applyHotKeys()
        }
    }
    /// Tampilkan ikon Memoir di menu bar macOS.
    @Published var showMenuBarIcon = Prefs.bool("memoir.menuBarIcon", default: true) {
        didSet { Prefs.set("memoir.menuBarIcon", showMenuBarIcon) }
    }
    /// Folder kustom penyimpanan hasil rekaman (kosong = default ~/Movies/Memoir).
    @Published var customRecordingsPath = Prefs.string(recordingsDirKey) ?? "" {
        didSet {
            Prefs.set(Self.recordingsDirKey, customRecordingsPath.isEmpty ? nil : customRecordingsPath)
            reloadLibrary()
        }
    }
    /// Notch dibuka dengan klik, bukan hover.
    @Published var openOnClick = Prefs.bool("memoir.openOnClick") {
        didSet { Prefs.set("memoir.openOnClick", openOnClick) }
    }
    /// Cahaya warna-warni di tepi panel saat terbuka.
    @Published var panelGlow = Prefs.bool("memoir.panelGlow", default: true) {
        didSet { Prefs.set("memoir.panelGlow", panelGlow) }
    }
    /// Status "buka saat login" dari macOS (diubah lewat `setLaunchAtLogin`).
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    /// Diisi NotchController: buka/tutup notch dari shortcut.
    var onToggleNotch: (() -> Void)?
    /// Kursor sedang singgah di notch tertutup: notch mengembang sedikit sebelum terbuka.
    @Published var isNotchHovered = false
    /// Pesan singkat yang turun sebentar dari notch tertutup (mis. rekaman tersimpan).
    @Published var peekMessage: String?
    /// Kartu rekaman sedang diseret keluar dari notch.
    var isDraggingRecording = false
    var isChoosingFolder = false
    /// Shortcut yang gagal didaftarkan (sudah dipakai aplikasi lain).
    @Published var failedShortcuts: [HotKeys.Action] = []

    /// Sedang bicara tapi mic ter-mute.
    @Published var mutedSpeech = false

    // Penanda momen untuk rekaman yang sedang berjalan
    @Published var markers: [Marker] = []
    /// Penanda terakhir, untuk umpan balik (border hijau) ±1,6 detik.
    @Published var markFlash: Marker?
    /// Nomor jendela panel notch (diisi NotchController), untuk opsi "notch ikut terekam".
    var notchWindowID: CGWindowID = 0
    private var markFlashTask: Task<Void, Never>?
    private let hotKeys = HotKeys()

    // Detail rekaman di Library (player + penanda + potong)
    @Published var openedRecording: RecordingFile? {
        didSet { if oldValue?.url != openedRecording?.url { setupDetailPlayer() } }
    }
    @Published var detailTime: Double = 0
    @Published var detailDuration: Double = 0
    @Published var detailPlaying = false
    @Published var detailRate: Float = 1.0
    @Published var detailMuted = false
    @Published var detailMarkers: [Marker] = []
    /// Tahan panel tetap terbuka meskipun kursor keluar (saat pin aktif).
    @Published var isPinned = false
    @Published var trimming = false
    @Published var trimStart: Double = 0
    @Published var trimEnd: Double = 0
    @Published var trimBusy = false
    var detailPlayer: AVPlayer?
    var detailObserver: Any?

    // Transkrip (lihat RecorderModel+Transcript): paling banyak `maxTranscripts` berjalan bersamaan.
    static let maxTranscripts = 2
    /// Pekerjaan transkrip per file. Tidak ada entri = tidak sedang dikerjakan.
    @Published var transcriptJobs: [URL: TranscriptJob] = [:]
    @Published var detailTranscript: Transcript?
    @Published var detailTab: DetailTab = .putar
    var transcriptQueue: [URL] = []
    var transcriptTasks: [URL: Task<Void, Never>] = [:]
    let transcriptLimit = RecorderModel.maxTranscripts
    @Published var library: [RecordingFile] = []
    @Published var libraryFilter: LibraryFilter = .semua
    @Published var librarySearch = "" {
        didSet { scheduleTranscriptSearch() }
    }
    /// Rekaman yang ISI transkripnya cocok dengan pencarian (selain yang namanya cocok).
    @Published var transcriptHits: Set<URL> = []
    var transcriptSearchTask: Task<Void, Never>?
    @Published var transcriptVocabulary = Prefs.string(WhisperModelSpec.vocabularyKey) ?? "" {
        didSet { Prefs.set(WhisperModelSpec.vocabularyKey, transcriptVocabulary) }
    }
    @Published var playingURL: URL?
    @Published var playProgress: Double = 0
    var player: AVAudioPlayer?
    var playTimer: Timer?

    /// Rasio tinggi/lebar preview saat ini; hanya berubah bila dimensi sumber berubah (tidak tiap frame).
    @Published var previewAspect: CGFloat?
    let previewBuffer = PreviewBuffer()
    @Published var isMuted = false
    @Published var isDiscarding = false
    @Published var elapsed: TimeInterval = 0
    @Published var message: String?

    // Sumber rekaman mode Meeting
    @Published var displays: [DisplayItem] = []
    @Published var apps: [AppItem] = []
    @Published var selectedSource: SourceID?
    @Published var pickerTab: PickerTab = .apps {
        didSet {
            if expanded && phase == .idle && mode == .tab { refreshThumbnails(force: true) }
        }
    }
    /// Aplikasi yang sedang dibuka (menampilkan jendela & tabnya).
    @Published var openedApp: pid_t? {
        didSet {
            if openedApp != oldValue { openedWindow = nil }
            if openedApp != nil, expanded && phase == .idle && mode == .tab { refreshThumbnails(force: true) }
        }
    }
    /// Jendela browser yang sedang dibuka (menampilkan opsi rekam jendela & daftar tab di dalamnya).
    @Published var openedWindow: CGWindowID? {
        didSet {
            if openedWindow != nil, expanded && phase == .idle && mode == .tab { refreshThumbnails(force: true) }
        }
    }
    /// Thumbnail live per sumber (kunci: `thumbKey`).
    @Published var thumbnails: [String: NSImage] = [:]
    /// Tab per browser (bundle ID), dikirim ekstensi Memoir lewat bridge.
    @Published var browserTabs: [String: [BrowserTab]] = [:]
    /// Metadata jendela per browser (bundle ID) untuk memetakan tab ke masing-masing jendela macOS.
    @Published var browserWindows: [String: [BrowserWindow]] = [:]
    /// Status sambungan ke ekstensi, ditampilkan di notch untuk diagnosis.
    @Published var bridgeInfo: [String] = []
    /// Browser yang ekstensinya sedang tersambung (halaman Browser di Pengaturan).
    @Published var browserLinks: [BrowserLink] = []
    @Published var lastFiles: [URL] = []

    // Voice memo
    @Published var mics: [MicDevice] = []
    @Published var selectedMicIDs: [String] = Prefs.strings("memoir.selectedMics") {
        didSet {
            Prefs.set("memoir.selectedMics", selectedMicIDs)
            updateMicPreview()
        }
    }
    @Published var memoOutput: MemoOutput = Prefs.raw("memoir.memoOutput", default: .gabung) {
        didSet { Prefs.set("memoir.memoOutput", memoOutput.rawValue) }
    }
    @Published var isPaused = false
    /// Naik tiap kali daftar mic dipindai ulang (untuk animasi tombol refresh).
    @Published var micScanID = 0
    @Published var micPermission: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published var isMicPreviewActive = false
    @Published var micInputVolume: Float = 0
    @Published var canAdjustMicVolume = false
    var micVolumeObserverRemover: (() -> Void)?
    var observedVolumeMicID: String?
    var lastMicVolumeWriteAt = Date.distantPast
    let micPreviewLevel = AudioLevel()
    /// Gelombang mic sebelum merekam (Online & Offline).
    let previewTape = LevelTape()
    var previewTapeStart: CFAbsoluteTime = 0
    let micMonitor = MicInputMonitor()
    /// Riwayat level dua jalur untuk pita gelombang saat merekam.
    let tape = LevelTape()
    let network = NetworkMonitor()

    // Diisi oleh NotchController.
    @Published var expanded = false {
        didSet {
            updateMicPreview()
            engine.setPreviewDetail(expanded: expanded, large: previewLarge)
            if expanded != oldValue { syncTabPreviewDetail() }
            if !expanded { cancelThumbnails() }
        }
    }
    @Published var hasNotch = false
    @Published var notchSize = CGSize(width: 190, height: 32)
    /// Tinggi terukur aktual dari isi notch per state UI (sumber tunggal ukuran notch).
    @Published private var measuredHeights: [NotchLayoutKey: CGFloat] = [:]

    /// Mode dari rekaman yang sedang berjalan.
    var activeMode: RecordingMode = .tab
    /// Apakah rekaman yang sedang berjalan cuma audio.
    var activeAudioOnly = false
    /// Apakah rekaman yang sedang berjalan memakai mic (untuk tombol mute).
    @Published var activeUsesMic = false
    var isStartingTabMic = false
    private var lateMicEngine: CaptureEngine?
    private var lateMicOffset: Double = 0
    private var countdownTask: Task<Void, Never>?
    let engine = CaptureEngine()
    var timer: Timer?
    /// Mode aplikasi: mengikuti jendela depan aplikasi selama merekam.
    var windowFollower: Task<Void, Never>?
    private var videoStallTask: Task<Void, Never>?
    /// Corat-coret layar (overlay macOS + komposit ke video / kanvas tab Chrome).
    let annotation = AnnotationModel()
    @Published var isAnnotating = false
    /// Ada nilainya = panel notch tertutup, tapi digambar seukuran contekan selama transisinya.
    @Published var notchHandoff: NotchHandoff?
    var activeAnnotationTarget: AnnotationTarget = .none
    @Published var activeAnnotationDisplayID: CGDirectDisplayID?
    private var startDate = Date()
    private var finalURL: URL?
    private var stopCompletions: [() -> Void] = []
    private var pausedTotal: TimeInterval = 0
    private var pauseBegan: Date?
    private var memoBase: URL?
    private var memoNames: [String] = []
    private var activeMemoOutput: MemoOutput = .gabung
    var isStarting = false
    /// Penghitung tick timer rekaman untuk cek ruang disk berkala, dan penanda peringatan sudah tampil.
    var diskTicks = 0
    var diskWarned = false

    // Sumber & tab browser
    var shareable: SCShareableContent?
    let bridge = Bridge()
    var thumbTask: Task<Void, Never>?
    var thumbsAt = Date.distantPast

    struct TabSession {
        let requestID: String
        let bundleID: String
        let tabID: Int
        let base: URL
        let micEnabled: Bool
    }
    @Published var activeSource: SourceID?
    var tabSession: TabSession?
    var tabTimeout: Task<Void, Never>?
    var tabStartedAt = Date()
    var micOffset: Double = 0

    init() {
        L10n.language = language
        bridge.onTabs = { [weak self] bundle, tabs, windows in
            Task { @MainActor in self?.updateTabs(bundle: bundle, tabs: tabs, windows: windows) }
        }
        bridge.onStatus = { [weak self] status in
            Task { @MainActor in self?.handleTabStatus(status) }
        }
        bridge.onFinished = { [weak self] requestID, file, ext, error in
            Task { @MainActor in self?.handleTabFinished(requestID: requestID, file: file, ext: ext, error: error) }
        }
        bridge.onPreview = { [weak self] requestID, data in
            Task { @MainActor in
                guard let self, self.tabSession?.requestID == requestID, self.phase == .recording else { return }
                self.setPreview(NSImage(data: data))
            }
        }
        bridge.onManifestsUpdated = { [weak self] in
            Task { @MainActor in self?.refreshBridgeInfo() }
        }
        bridge.onAnnotateState = { [weak self] requestID, supported, count, escape in
            Task { @MainActor in
                guard let self, self.tabSession?.requestID == requestID else { return }
                self.annotation.tabSupported = supported
                if !supported {
                    self.message = L10n.annotateTabUnsupportedMessage
                }
                if let count { self.annotation.tabStrokeCount = count }
                if escape { self.annotation.selectPointer() }
                self.syncTabControlState()
            }
        }
        bridge.onControl = { [weak self] requestID, payload in
            Task { @MainActor in self?.handleTabControl(requestID: requestID, payload: payload) }
        }
        bridge.start()
        annotation.onActiveChanged = { [weak self] active in
            self?.isAnnotating = active
            self?.syncTabControlState()
        }
        annotation.onSyncCapture = { [weak self] in
            self?.syncCaptureAnnotations()
        }
        annotation.onTabCommand = { [weak self] cmd in
            self?.sendTabAnnotationCommand(cmd)
        }
        annotation.onFocusTab = { [weak self] in
            self?.focusRecordingSource()
        }
        engine.onMutedSpeech = { [weak self] on in
            Task { @MainActor in self?.handleMutedSpeech(on) }
        }
        hotKeys.onAction = { [weak self] action in
            Task { @MainActor in self?.handleHotKey(action) }
        }
        applyHotKeys()
        refreshBridgeInfo()
        engine.onPreview = { [weak self] image in
            Task { @MainActor in
                guard let self, self.phase == .recording, self.showsPreview else { return }
                self.setPreview(NSImage(cgImage: image, size: .zero))
            }
        }

        refreshMics()
        AudioDevices.observeChanges { [weak self] in
            Task { @MainActor in self?.refreshMics() }
        }
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshMics() }
            }
        }
        engine.onSystemLevel = { [weak self] raw in
            Task { @MainActor in self?.recordTape(raw, lane: .meeting) }
        }
        engine.onMicLevel = { [weak self] raw in
            Task { @MainActor in self?.recordTape(raw, lane: .mic) }
        }
        // Tab Chrome: suara tab dihitung di ekstensi, supaya gelombang ikut suara meeting, bukan cuma mic.
        bridge.onLevel = { [weak self] requestID, raw in
            Task { @MainActor in
                guard let self, self.tabSession?.requestID == requestID else { return }
                self.recordTape(raw, lane: .meeting)
            }
        }
        engine.onInterrupted = { [weak self] in
            Task { @MainActor in
                guard let self, self.phase == .recording else { return }
                self.stop { [weak self] in
                    guard let self else { return }
                    self.message = [self.message, L10n.recordingInterruptedMessage].compactMap { $0 }.joined(separator: " ")
                }
            }
        }
    }

    private func recordTape(_ raw: Float, lane: LevelTape.Lane) {
        guard phase == .recording, !isPaused else { return }
        tape.push(raw, lane: lane, at: recordingTime)
    }

    // MARK: - Ukuran notch

    var topInset: CGFloat { hasNotch ? notchSize.height : 24 }

    /// Nama browser aktif untuk pesan panduan ekstensi.
    var activeBrowserName: String {
        guard let id = tabSession?.bundleID else { return "Chrome" }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first,
           let name = app.localizedName, !name.isEmpty {
            return name
        }
        return Browsers.displayName(for: id)
    }

    var activeBrowserIcon: NSImage? {
        guard let id = tabSession?.bundleID else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.icon
            ?? apps.first { $0.bundleID == id }?.icon
    }

    /// Sedang merekam video di Online -> tampilkan PiP.
    var showsPreview: Bool {
        (phase == .recording || phase == .saving) && activeMode == .tab && !activeAudioOnly
    }

    /// Corat-coret saat merekam tersedia untuk semua jenis rekaman video (Layar, Aplikasi, Jendela, Tab).
    var canAnnotateInRecording: Bool {
        activeMode == .tab && !activeAudioOnly
    }

    func toggleAnnotation() {
        if phase == .recording && !canAnnotateInRecording { return }
        if phase == .waiting || phase == .saving || phase == .countdown { return }
        withAnimation(Motion.spring) {
            annotation.toggle()
        }
    }

    func syncCaptureAnnotations() {
        engine.setAnnotations(AnnotationSnapshot(strokes: annotation.strokes,
                                                 draft: annotation.draft,
                                                 target: activeAnnotationTarget))
    }

    private func sendTabAnnotationCommand(_ cmd: AnnotationTabCommand) {
        guard let session = tabSession else { return }
        switch cmd {
        case .syncState(let active, let tool, let color):
            bridge.sendAnnotation([
                "cmd": "state",
                "active": active,
                "tool": tool.rawValue,
                "color": color.hex,
            ], requestID: session.requestID)
        case .undo:
            bridge.sendAnnotation(["cmd": "undo"], requestID: session.requestID)
        case .clear:
            bridge.sendAnnotation(["cmd": "clear"], requestID: session.requestID)
        case .destroy:
            bridge.sendAnnotation(["cmd": "destroy"], requestID: session.requestID)
        }
        syncTabControlState()
    }

    var activeLabel: (title: String, icon: String) {
        if activeAudioOnly && activeMode == .tab { return (L10n.onlineAudioLabel, "waveform") }
        return (activeMode.title, activeMode.icon)
    }

    /// Tinggi baris indikator saat tertutup (tanpa pesan yang turun di bawahnya).
    var collapsedBarHeight: CGFloat { collapsedBaseSize.height }
    static let peekHeight: CGFloat = 44

    var collapsedSize: CGSize {
        var size = collapsedBaseSize
        if peekMessage != nil {
            size.width = max(size.width, 400)
            size.height += Self.peekHeight
        } else if isNotchHovered, !showsAnnotationTools {
            size.width += 20
            size.height += 4
        }
        return size
    }

    private var collapsedBaseSize: CGSize {
        if showsAnnotationTools {
            return CGSize(width: (hasNotch ? notchSize.width : 0) + Self.annotationWing * 2,
                          height: hasNotch ? notchSize.height : 32)
        }
        if hasNotch {
            let wings: CGFloat = phase == .idle ? (collapsedTranscript == nil ? 0 : 96)
                : (phase == .waiting ? 84 : (showsPreview ? 220 : 184))
            return CGSize(width: notchSize.width + wings, height: notchSize.height)
        }
        if phase == .idle { return CGSize(width: 112, height: collapsedTranscript == nil ? 18 : 24) }
        if phase == .waiting { return CGSize(width: 84, height: 24) }
        return CGSize(width: showsPreview ? 240 : 196, height: 24)
    }

    var layoutKey: NotchLayoutKey {
        NotchLayoutKey(phase: phase,
                       mode: mode,
                       audioOnly: audioOnly,
                       showingLibrary: showingLibrary,
                       showingMirror: showingMirror,
                       showingHome: showingHome,
                       annotationOpen: showsAnnotationTools,
                       detailOpen: openedRecording != nil,
                       showsPreview: showsPreview,
                       previewLarge: previewLarge,
                       mutedSpeech: mutedSpeech,
                       hasMessage: message != nil,
                       micListRows: min(max(mics.count, 1), 4),
                       noMics: mics.isEmpty,
                       multiMic: selectedMicIDs.count > 1,
                       onlineMicRow: mode == .tab && onlineMic,
                       topInset: topInset,
                       language: language)
    }

    func recordMeasuredHeight(_ height: CGFloat, for key: NotchLayoutKey? = nil) {
        guard height > 40 else { return }
        let targetKey = key ?? layoutKey
        if let existing = measuredHeights[targetKey], abs(existing - height) <= 0.5 { return }
        measuredHeights[targetKey] = height
    }

    var expandedSize: CGSize {
        if let measured = measuredHeights[layoutKey] {
            return CGSize(width: expandedWidth, height: measured)
        }
        return CGSize(width: expandedWidth, height: fallbackExpandedHeight)
    }

    /// Lebar mengikuti isi halaman, bukan satu ukuran untuk semua.
    private var expandedWidth: CGFloat {
        switch phase {
        case .idle where showingMirror: return 560
        case .idle where showingLibrary: return openedRecording == nil ? 720 : 620
        case .idle where showingHome: return 760
        case .idle: return mode == .tab ? 640 : 560
        case .countdown: return 470
        // Ramping, supaya tidak menutupi popup ekstensi yang justru harus diklik.
        case .waiting: return 384
        // Alat gambar melebar di baris kontrol: panelnya ikut melebar supaya tombol lain tetap muat.
        case .recording where showsAnnotationTools: return 690
        case .recording, .saving: return showsPreview && previewLarge ? 630 : 560
        }
    }

    private var fallbackExpandedHeight: CGFloat {
        let body: CGFloat
        switch phase {
        case .idle where showingMirror:
            body = 254
        case .idle where showingLibrary:
            body = openedRecording == nil ? 364 : 440
        case .idle where showingHome:
            body = 240
        case .idle:
            switch mode {
            case .tab: body = 382
            case .voiceMemo: body = 174 + micListHeight
            }
        case .countdown: body = 160
        case .waiting: body = 128
        case .recording, .saving:
            body = (showsPreview ? 312 : 270) + (showsPreview && previewLarge ? 262 : 0) + (mutedSpeech ? 50 : 0)
        }
        return body + topInset
    }

    var micListHeight: CGFloat { CGFloat(min(max(mics.count, 1), 4)) * 53 - 5 }

    var elapsedText: String {
        let t = Int(elapsed)
        return t >= 3600
            ? String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
            : String(format: "%02d:%02d", t / 60, t % 60)
    }

    // MARK: - Folder

    private static let recordingsDirKey = "memoir.recordingsDir"

    static var defaultRecordingsDir: URL {
        let base = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies")
        return base.appendingPathComponent("Memoir", isDirectory: true)
    }

    static var recordingsDir: URL {
        if let custom = Prefs.string(recordingsDirKey), !custom.isEmpty {
            let dir = URL(fileURLWithPath: custom, isDirectory: true)
            if (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
               FileManager.default.isWritableFile(atPath: dir.path) {
                return dir
            }
        }
        let dir = defaultRecordingsDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var isCustomRecordingsDir: Bool { !customRecordingsPath.isEmpty }

    var recordingsDirDisplay: String {
        let path = (isCustomRecordingsDir ? URL(fileURLWithPath: customRecordingsPath, isDirectory: true) : Self.defaultRecordingsDir)
            .standardizedFileURL.path
        return Self.displayPath(path)
    }

    static func displayPath(_ rawPath: String) -> String {
        let path = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    func chooseRecordingsFolder() {
        guard !isChoosingFolder else { return }
        isChoosingFolder = true
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = Self.recordingsDir
        panel.prompt = L10n.settingsChooseFolderPrompt
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        NSApp.activate(ignoringOtherApps: true)
        let response = panel.runModal()
        isChoosingFolder = false
        guard response == .OK, let url = panel.url else { return }
        let chosen = url.standardizedFileURL.path
        let fallback = Self.defaultRecordingsDir.standardizedFileURL.path
        customRecordingsPath = chosen == fallback ? "" : chosen
        lastFiles = []
    }

    func resetRecordingsFolder() {
        customRecordingsPath = ""
        lastFiles = []
    }

    // MARK: - Jeda, penanda momen, shortcut

    func togglePause() {
        guard phase == .recording else { return }
        isPaused.toggle()
        engine.setPaused(isPaused)
        lateMicEngine?.setPaused(isPaused)
        // Tab browser: rekamannya ada di ekstensi, jeda juga di sana.
        if let session = tabSession { bridge.setPaused(isPaused, requestID: session.requestID) }
        if isPaused {
            pauseBegan = Date()
        } else if let began = pauseBegan {
            pausedTotal += Date().timeIntervalSince(began)
            pauseBegan = nil
        }
        syncTabControlState()
    }

    /// Detik rekaman saat ini (tanpa bagian yang dijeda).
    var recordingTime: Double {
        guard phase == .recording else { return elapsed }
        let pausedNow = pauseBegan.map { Date().timeIntervalSince($0) } ?? 0
        return max(Date().timeIntervalSince(startDate) - pausedTotal - pausedNow, 0)
    }

    /// Klik dua kali notch, tombol pin, atau ⌘⇧M saat merekam.
    func addMarker(label: String? = nil) {
        guard phase == .recording else { return }
        let marker = Marker(time: recordingTime, label: label)
        markers.append(marker)
        markFlash = marker
        syncTabControlState()
        markFlashTask?.cancel()
        markFlashTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            self?.markFlash = nil
            self?.syncTabControlState()
        }
    }

    func applyHotKeys() {
        if shortcutsEnabled {
            hotKeys.register()
            failedShortcuts = hotKeys.failed
        } else {
            hotKeys.unregister()
            failedShortcuts = []
        }
    }

    private func handleHotKey(_ action: HotKeys.Action) {
        switch action {
        case .toggleRecord:
            switch phase {
            case .idle: start()
            case .countdown, .waiting, .recording: stop()
            case .saving: break
            }
        case .togglePause:
            if phase == .recording { togglePause() }
        case .toggleMute:
            if phase == .recording { toggleMute() }
        case .mark:
            addMarker()
        case .toggleAnnotate:
            toggleAnnotation()
        case .toggleNotch:
            onToggleNotch?()
        case .toggleCue:
            CueCardController.shared.toggle()
        }
    }

    // MARK: - Rekam

    private func handleMutedSpeech(_ on: Bool) {
        mutedSpeech = on && mutedAlert && phase == .recording
    }

    func toggleMute() {
        guard phase == .recording, !isDiscarding else { return }
        if !activeUsesMic {
            guard !isStartingTabMic else { return }
            isStartingTabMic = true
            let session = tabSession
            Task {
                defer { isStartingTabMic = false }
                let granted = await AVCaptureDevice.requestAccess(for: .audio)
                micPermission = AVCaptureDevice.authorizationStatus(for: .audio)
                guard self.phase == .recording, !self.isDiscarding else { return }
                guard granted else {
                    self.message = L10n.micPermissionSettingsMessage
                    return
                }
                if let session {
                    guard self.tabSession?.requestID == session.requestID else { return }
                    self.isMuted = false
                    self.mutedSpeech = false
                    self.activeUsesMic = true
                    MuteSound.play(muted: false)
                    self.syncTabControlState()
                    await startTabMic(requestID: session.requestID)
                } else {
                    await startLateMic()
                }
            }
            return
        }
        isMuted.toggle()
        engine.setMuted(isMuted)
        lateMicEngine?.setMuted(isMuted)
        MuteSound.play(muted: isMuted)
        if !isMuted { mutedSpeech = false }
        syncTabControlState()
    }

    /// Menyalakan mic di tengah rekaman layar/jendela/app yang awalnya dimulai tanpa mic.
    private func startLateMic() async {
        guard let mic = onlineMicDevice() else {
            activeUsesMic = false
            message = L10n.tabMicMissingMessage
            return
        }
        let micEngine = CaptureEngine()
        micEngine.onMicLevel = { [weak self] raw in
            Task { @MainActor in self?.recordTape(raw, lane: .mic) }
        }
        micEngine.onMutedSpeech = { [weak self] on in
            Task { @MainActor in self?.handleMutedSpeech(on) }
        }
        micEngine.setMuted(false)
        micEngine.setPaused(isPaused)
        let url = Recovery.workFile("memoir-latemic-\(UUID().uuidString).mov")
        lateMicOffset = recordingTime
        do {
            try await micEngine.start(source: .microphones([mic.uniqueID]), outputURL: url)
        } catch {
            activeUsesMic = false
            message = L10n.tabMicFailedMessage
            return
        }
        guard phase == .recording, !isDiscarding else {
            if let unused = await micEngine.stop() {
                try? FileManager.default.removeItem(at: unused)
            }
            return
        }
        lateMicEngine = micEngine
        isMuted = false
        mutedSpeech = false
        activeUsesMic = true
        MuteSound.play(muted: false)
    }

    func start() {
        guard phase == .idle, !isStarting else { return }
        message = nil
        showingLibrary = false
        showingMirror = false

        // Validasi sumber / mic lebih dulu supaya tidak menghitung mundur sebelum gagal.
        if mode == .tab {
            guard let selected = selectedSource, isAvailable(selected) else {
                message = L10n.selectSourceFirstMessage
                return
            }
        } else {
            let ids = selectedMicIDs.filter { id in mics.contains { $0.id == id } }
            guard !ids.isEmpty else {
                message = L10n.selectAtLeastOneMicMessage
                return
            }
        }

        // Tab browser: konfirmasi di ekstensi dulu, baru hitung mundur di notch.
        let isBrowserTab: Bool
        if mode == .tab, case .tab = selectedSource {
            isBrowserTab = true
        } else {
            isBrowserTab = false
        }

        let delay = isBrowserTab ? 0 : countdownDelay.rawValue
        if delay > 0 {
            startCountdown(seconds: delay) { [weak self] in
                self?.beginRecording()
            }
            return
        }
        beginRecording()
    }

    func startCountdown(seconds delay: Int, onFinish: @escaping @MainActor () -> Void) {
        countdownTask?.cancel()
        countdownRemaining = delay
        withAnimation(Motion.spring) { phase = .countdown }
        countdownTask = Task { [weak self] in
            for step in stride(from: delay, through: 1, by: -1) {
                guard !Task.isCancelled, let self, self.phase == .countdown else { return }
                self.countdownRemaining = step
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard !Task.isCancelled, let self, self.phase == .countdown else { return }
            self.countdownTask = nil
            onFinish()
        }
    }

    private func beginRecording() {
        guard (phase == .idle || phase == .countdown), !isStarting else { return }
        isStarting = true
        let mode = self.mode

        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        // Nama file otomatis menyertakan judul tab/jendela/aplikasi.
        let titleSuffix = mode == .tab ? (contextTitle(for: selectedSource).map { " · " + $0 } ?? "") : ""
        let base = "Memoir \(stamp.string(from: Date()))" + titleSuffix
        let dir = Self.recordingsDir

        lateMicEngine = nil
        lateMicOffset = 0
        Task {
            defer {
                isStarting = false
                updateMicPreview()
            }
            await stopMicPreviewAndWait()
            do {
                let free = DiskGuard.lowestAvailable(folder: dir)
                guard DiskGuard.canStart(availableBytes: free) else {
                    phase = .idle
                    message = L10n.diskTooLowToStartMessage(gigabytes: Double(free ?? 0) / 1_073_741_824)
                    return
                }
                // Online: mic hanya bila tombol mic dinyalakan. Offline: selalu.
                let wantsMic = mode == .tab ? onlineMic : true
                let micGranted = wantsMic ? await AVCaptureDevice.requestAccess(for: .audio) : false
                if wantsMic {
                    micPermission = AVCaptureDevice.authorizationStatus(for: .audio)
                }
                activeUsesMic = micGranted

                let source: CaptureSource
                var follow: (pid: pid_t, windowID: CGWindowID)?
                let output = Recovery.workFile("memoir-\(UUID().uuidString).mov")
                switch mode {
                case .tab:
                    guard let selected = selectedSource, isAvailable(selected) else {
                        phase = .idle
                        message = L10n.selectSourceFirstMessage
                        return
                    }
                    let onlyAudio = audioOnly
                    if case .tab(let bundleID, let tabID) = selected {
                        requestTab(bundleID: bundleID, tabID: tabID, base: dir.appendingPathComponent(base),
                                   micEnabled: micGranted, audioOnly: onlyAudio)
                        return
                    }
                    guard let capture = await liveCaptureTarget(for: selected, video: !onlyAudio) else {
                        phase = .idle
                        message = L10n.sourceNotFoundMessage
                        return
                    }
                    follow = capture.followed
                    activeSource = selected
                    if let pid = capture.followed?.pid,
                       let running = NSRunningApplication(processIdentifier: pid), running.isHidden {
                        running.unhide()
                    }
                    activeAnnotationTarget = onlyAudio ? .none : capture.annotationTarget
                    activeAnnotationDisplayID = onlyAudio ? nil : capture.displayID
                    annotation.isTabMode = false
                    if onlyAudio && annotation.isActive {
                        annotation.deactivate(clearStrokes: true)
                    } else {
                        syncCaptureAnnotations()
                    }
                    source = onlyAudio
                        ? .audio(capture.filter, includeMic: micGranted)
                        : .video(capture.filter, pointSize: capture.pointSize, scale: capture.scale,
                                 includeMic: micGranted)
                    finalURL = dir.appendingPathComponent(base + (onlyAudio ? " (audio).m4a" : ".mp4"))
                    activeAudioOnly = onlyAudio
                    if wantsMic && !micGranted { message = L10n.onlineMicDeniedMessage }

                case .voiceMemo:
                    activeAnnotationTarget = .none
                    activeAnnotationDisplayID = nil
                    annotation.isTabMode = false
                    if annotation.isActive { annotation.deactivate(clearStrokes: true) }
                    guard micGranted else {
                        phase = .idle
                        message = L10n.micPermissionVoiceMemoMessage
                        return
                    }
                    let ids = selectedMicIDs.filter { id in mics.contains { $0.id == id } }
                    guard !ids.isEmpty else {
                        phase = .idle
                        message = L10n.selectAtLeastOneMicMessage
                        return
                    }
                    source = .microphones(ids)
                    memoBase = dir.appendingPathComponent(base)
                    memoNames = ids.map { id in mics.first { $0.id == id }?.name ?? "Mic" }
                    activeMemoOutput = memoOutput
                    isMuted = false
                }

                engine.setMuted(isMuted)
                engine.setPreviewDetail(expanded: expanded, large: previewLarge)
                setPreview(nil)
                if mode != .tab { activeAudioOnly = false }
                engine.preferredMicUID = onlineMicID
                try await engine.start(source: source, outputURL: output)

                activeMode = mode
                beginRecordingClock()
                if let follow { startWindowFollower(pid: follow.pid, windowID: follow.windowID) }
                if mode == .tab && !activeAudioOnly { scheduleVideoFrameCheck() }
            } catch {
                activeSource = nil
                activeAnnotationTarget = .none
                activeAnnotationDisplayID = nil
                phase = .idle
                message = L10n.startRecordingFailed(error.localizedDescription, isVoiceMemo: mode == .voiceMemo)
            }
        }
    }

    func beginRecordingClock() {
        countdownRemaining = 0
        markers = []
        tape.reset()
        markFlash = nil
        mutedSpeech = false
        isPaused = false
        pausedTotal = 0
        pauseBegan = nil
        startDate = Date()
        elapsed = 0
        diskTicks = 0
        diskWarned = false
        phase = .recording
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.phase == .recording, !self.isPaused else { return }
                self.diskTicks += 1
                if self.diskTicks % 20 == 0 { self.checkDiskWhileRecording() }
                let now = Date().timeIntervalSince(self.startDate) - self.pausedTotal
                self.tape.advance(to: now)
                // Angkanya hanya menampilkan detik; tidak perlu menggambar ulang notch dua kali per detik.
                if Int(now) != Int(self.elapsed) { self.elapsed = now }
            }
        }
    }

    func stop(completion: (() -> Void)? = nil) {
        if let completion { stopCompletions.append(completion) }

        // Batalkan hitung mundur sebelum rekaman dimulai.
        if phase == .countdown {
            countdownTask?.cancel()
            countdownTask = nil
            countdownRemaining = 0
            if let session = tabSession {
                bridge.cancel(requestID: session.requestID)
                endTabSession(message: L10n.countdownCancelledMessage)
                return
            }
            message = L10n.countdownCancelledMessage
            withAnimation(Motion.spring) { phase = .idle }
            flushStopCompletions()
            return
        }
        // Masih menunggu konfirmasi di Chrome: batalkan.
        if phase == .waiting {
            if let session = tabSession { bridge.cancel(requestID: session.requestID) }
            endTabSession(message: L10n.tabCancelledMessage)
            return
        }
        guard phase == .recording, !isDiscarding else {
            if phase == .idle { flushStopCompletions() }
            return
        }
        phase = .saving
        invalidateTimers()
        let mode = activeMode

        isPaused = false
        pauseBegan = nil

        // Tab browser: minta ekstensi berhenti; hasilnya datang lewat handleTabFinished.
        if let session = tabSession {
            bridge.stop(requestID: session.requestID)
            tabTimeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled, let self else { return }
                // Browser tidak menjawab: simpan potongan yang sudah diterima.
                self.bridge.abort(requestID: session.requestID)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                // Bridge pun tidak punya rekamannya lagi: tetap kembalikan notch ke keadaan normal.
                if self.tabSession?.requestID == session.requestID, self.phase == .saving {
                    self.handleTabFinished(requestID: session.requestID, file: nil, ext: "webm",
                                           error: L10n.browserUnresponsiveOnSave)
                }
            }
            return
        }

        Task {
            let raw = await engine.stop()
            let lateMic = await lateMicEngine?.stop()
            lateMicEngine = nil
            var files: [URL] = []
            if let raw {
                switch mode {
                case .tab:
                    var micStem: URL?
                    if let finalURL, MixSettings.keepMicStem {
                        micStem = await PostProcessor.exportMicStem(raw: raw, extraAudio: lateMic, extraOffset: lateMicOffset,
                                                                    to: PostProcessor.micStemURL(for: finalURL))
                    }
                    if let finalURL, activeAudioOnly {
                        files = [await PostProcessor.finalizeAudio(raw: raw, final: finalURL,
                                                                   extraAudio: lateMic, extraOffset: lateMicOffset)]
                    } else if let finalURL {
                        files = [await PostProcessor.finalize(raw: raw, final: finalURL,
                                                              extraAudio: lateMic, extraOffset: lateMicOffset)]
                    } else {
                        if let lateMic { try? FileManager.default.removeItem(at: lateMic) }
                        files = [raw]
                    }
                    if let micStem { files.append(micStem) }
                case .voiceMemo:
                    if let lateMic { try? FileManager.default.removeItem(at: lateMic) }
                    if let memoBase {
                        files = await PostProcessor.finalizeMemo(raw: raw, base: memoBase,
                                                                 names: memoNames, output: activeMemoOutput)
                    } else { files = [raw] }
                }
            } else if let lateMic {
                try? FileManager.default.removeItem(at: lateMic)
            }
            report(files)
            finishToIdle()
        }
    }

    /// Hentikan rekaman tanpa menyimpan hasil (dibuang). Berlaku untuk mode Online maupun Offline.
    func discard() {
        if phase == .waiting || phase == .countdown {
            stop()
            return
        }
        guard phase == .recording, !isDiscarding else { return }

        isDiscarding = true
        invalidateTimers()
        isPaused = false
        pauseBegan = nil

        let session = tabSession
        tabSession = nil
        finalURL = nil
        memoBase = nil
        memoNames = []

        if let session {
            bridge.cancel(requestID: session.requestID)
        }

        Task {
            if let raw = await engine.stop() {
                try? FileManager.default.removeItem(at: raw)
            }
            if let lateMic = await lateMicEngine?.stop() {
                try? FileManager.default.removeItem(at: lateMic)
            }
            lateMicEngine = nil
            message = L10n.recordingDiscardedMessage
            finishToIdle()
        }
    }

    func invalidateTimers() {
        countdownTask?.cancel()
        countdownTask = nil
        tabTimeout?.cancel()
        tabTimeout = nil
        videoStallTask?.cancel()
        videoStallTask = nil
        timer?.invalidate()
        timer = nil
        windowFollower?.cancel()
        windowFollower = nil
    }

    func setPreview(_ image: NSImage?) {
        previewBuffer.image = image
        guard let image, image.size.width > 1, image.size.height > 1 else {
            if image == nil, previewAspect != nil { previewAspect = nil }
            return
        }
        let aspect = image.size.height / image.size.width
        if let existing = previewAspect, abs(existing - aspect) <= 0.01 { return }
        previewAspect = aspect
    }

    /// Bila sumber aplikasi/jendela tidak mengirim frame video sama sekali (umumnya karena jendela
    /// ter-minimize di Dock atau app di-hide dengan ⌘H), bangunkan sumber lalu beri peringatan bila masih kosong.
    private func scheduleVideoFrameCheck() {
        videoStallTask?.cancel()
        guard let source = activeSource else { return }
        switch source {
        case .app, .window: break
        case .display, .tab: return
        }
        videoStallTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, !Task.isCancelled, self.phase == .recording, self.previewBuffer.image == nil else { return }
            self.focusRecordingSource()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, self.phase == .recording, self.previewBuffer.image == nil else { return }
            self.message = L10n.windowMinimizedWarning
        }
    }

    func report(_ files: [URL], note: String? = nil) {
        lastFiles = files
        if !markers.isEmpty { files.forEach { MarkerStore.save(markers, for: $0) } }
        switch files.count {
        case 0: message = L10n.emptyRecordingMessage
        case 1: message = L10n.savedSingleMessage(files[0].lastPathComponent)
        default: message = L10n.savedMultipleMessage(count: files.count, list: files.map(\.lastPathComponent).joined(separator: ", "))
        }
        if files.contains(where: { $0.pathExtension.lowercased() == "mov" }) {
            message = (message ?? "") + " " + L10n.processingFallbackNote
        }
        if let note, !note.isEmpty { message = (message ?? "") + " " + note }
    }

    /// Selesai (tersimpan, batal, atau gagal): kembali ke halaman awal dengan pilihan kosong.
    func finishToIdle() {
        activeAnnotationTarget = .none
        activeAnnotationDisplayID = nil
        annotation.deactivate(clearStrokes: true)
        annotation.isTabMode = false
        syncCaptureAnnotations()
        setPreview(nil)
        // Semua perubahan tampilan dalam satu animasi, supaya ukuran notch dan isinya bergerak bersama.
        withAnimation(Motion.spring) {
            markers = []
            markFlash = nil
            mutedSpeech = false
            isPaused = false
            isMuted = false
            isDiscarding = false
            activeUsesMic = false
            isStartingTabMic = false
            activeSource = nil
            selectedSource = nil
            openedApp = nil
            openedWindow = nil
            pickerTab = .apps
            phase = .idle
        }
        flushStopCompletions()
        if showingLibrary { reloadLibrary() }
    }

    private func flushStopCompletions() {
        let pending = stopCompletions
        stopCompletions = []
        pending.forEach { $0() }
    }
}
