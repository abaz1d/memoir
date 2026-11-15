import AppKit
import AVFoundation
import ScreenCaptureKit
import SwiftUI

enum RecordingMode: String, CaseIterable, Identifiable {
    case tab, systemAudio, voiceMemo

    var id: String { rawValue }
    var title: String {
        switch self {
        case .tab: return "Online"
        case .systemAudio: return "Audio Mac"
        case .voiceMemo: return "Offline"
        }
    }
    var icon: String {
        switch self {
        case .tab: return "globe"
        case .systemAudio: return "speaker.wave.2.fill"
        case .voiceMemo: return "person.2.fill"
        }
    }
    var hint: String {
        switch self {
        case .tab: return "Meeting online: video + suara dari sumber yang dipilih"
        case .systemAudio: return "Hanya audio internal Mac, tanpa mic dan tanpa video"
        case .voiceMemo: return "Meeting tatap muka: rekam dari mikrofon"
        }
    }
    /// Tab yang tampil di notch. "Audio Mac" kini jadi toggle "Cuma audio" di Online.
    static let visible: [RecordingMode] = [.tab, .voiceMemo]
    var usesMic: Bool { self != .systemAudio }
}

/// `waiting` = menunggu Anda klik "Rekam" di popup ekstensi Chrome.
enum Phase { case idle, waiting, recording, saving }

/// Level suara terkini 0...1. Sengaja bukan ObservableObject: WaveView membacanya tiap frame.
final class AudioLevel {
    var value: Float = 0
}

/// Hasil voice memo bila memakai lebih dari satu mic.
enum MemoOutput: String, CaseIterable, Identifiable {
    case gabung, terpisah, keduanya
    var id: String { rawValue }
    var title: String {
        switch self {
        case .gabung: return "Gabung"
        case .terpisah: return "Terpisah"
        case .keduanya: return "Keduanya"
        }
    }
}

struct MicDevice: Identifiable, Hashable {
    let id: String
    let name: String
    var icon: String = "mic"
    var isDefault = false
}

struct WindowItem: Identifiable {
    let id: CGWindowID
    let title: String
    let appName: String
    let window: SCWindow
}

/// Resolusi rekaman video (Online). Preview di notch selalu versi kecil.
enum VideoResolution: Int, CaseIterable, Identifiable {
    case native = 0, p1080 = 1080, p720 = 720
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .native: return "Asli"
        case .p1080: return "1080p"
        case .p720: return "720p"
        }
    }
    /// Tinggi maksimum dalam piksel; nil = mengikuti sumber.
    var maxHeight: CGFloat? { self == .native ? nil : CGFloat(rawValue) }
    /// Untuk ekstensi Chrome (tab): "Asli" dibatasi 2160p.
    var tabMaxHeight: Int { self == .native ? 2160 : rawValue }
}

/// Satu file di folder rekaman (untuk daftar di notch).
struct RecordingFile: Identifiable, Hashable {
    let url: URL
    let date: Date
    let size: Int64
    var duration: Double?
    var markerCount = 0

    var id: URL { url }
    var isAudio: Bool { ["m4a", "mp3", "wav", "aac"].contains(url.pathExtension.lowercased()) }
    /// Nama tanpa awalan "Memoir " dan tanpa ekstensi.
    var title: String {
        let name = url.deletingPathExtension().lastPathComponent
        return name.hasPrefix("Memoir ") ? String(name.dropFirst(7)) : name
    }
}

enum LibraryFilter: String, CaseIterable, Identifiable {
    case semua = "Semua", audio = "Audio", video = "Video"
    var id: String { rawValue }
}

/// Tab di pemilih sumber (gaya Discord).
enum PickerTab { case apps, screens }

/// Yang dipilih untuk direkam di mode Meeting.
enum SourceID: Hashable {
    case display(CGDirectDisplayID)
    case app(pid_t)
    case window(CGWindowID)
    /// Tab browser, direkam lewat ekstensi Chrome.
    case tab(bundleID: String, tabID: Int)
}

struct DisplayItem: Identifiable {
    let id: CGDirectDisplayID
    let name: String
    let display: SCDisplay
}

struct AppItem: Identifiable {
    let id: pid_t
    let name: String
    let bundleID: String
    let icon: NSImage?
    let app: SCRunningApplication
    let windows: [WindowItem]
}

enum Browsers {
    private static let prefixes = [
        "com.google.Chrome", "com.apple.Safari", "company.thebrowser.", "com.microsoft.edgemac",
        "org.mozilla.", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
        "org.chromium.Chromium", "app.zen-browser.", "com.duckduckgo.", "ai.perplexity.comet",
    ]
    /// Browser yang bisa memakai ekstensi Memoir (berbasis Chromium).
    private static let chromium = [
        "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser",
        "org.chromium.Chromium", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
    ]
    static func matches(_ bundleID: String) -> Bool {
        prefixes.contains { bundleID.hasPrefix($0) }
    }
    static func isChromium(_ bundleID: String) -> Bool {
        chromium.contains { bundleID.hasPrefix($0) }
    }
}

@MainActor
final class RecorderModel: ObservableObject {
    @Published var mode: RecordingMode = .tab {
        didSet { if mode == .tab, phase == .idle { refreshSources() } }
    }
    @Published var phase: Phase = .idle
    /// Online: rekam suara saja (tanpa video & tanpa PiP).
    @Published var audioOnly = UserDefaults.standard.bool(forKey: "memoir.audioOnly") {
        didSet { UserDefaults.standard.set(audioOnly, forKey: "memoir.audioOnly") }
    }
    @Published var resolution: VideoResolution = {
        let saved = UserDefaults.standard.object(forKey: "memoir.videoResolution") as? Int
        return saved.flatMap(VideoResolution.init(rawValue:)) ?? .p720
    }() {
        didSet { UserDefaults.standard.set(resolution.rawValue, forKey: "memoir.videoResolution") }
    }
    /// Online: ikutkan mic Anda (selain suara sumber). Default mati.
    @Published var onlineMic = false
    // Daftar rekaman
    @Published var showingLibrary = false {
        didSet {
            if showingLibrary {
                showingSettings = false
                reloadLibrary()
            } else {
                stopPlayback()
                librarySearch = ""
                openedRecording = nil
            }
        }
    }
    @Published var showingSettings = false {
        didSet { if showingSettings { showingLibrary = false } }
    }

    // Pengaturan (tersimpan)
    /// Notch Memoir ikut terlihat di rekaman Layar penuh.
    @Published var notchInRecording = UserDefaults.standard.bool(forKey: "memoir.notchInRecording") {
        didSet { UserDefaults.standard.set(notchInRecording, forKey: "memoir.notchInRecording") }
    }
    /// Nama file memakai judul tab/jendela/aplikasi.
    @Published var autoName = (UserDefaults.standard.object(forKey: "memoir.autoName") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(autoName, forKey: "memoir.autoName") }
    }
    @Published var blinkIndicator = (UserDefaults.standard.object(forKey: "memoir.blink") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(blinkIndicator, forKey: "memoir.blink") }
    }
    /// Peringatan "bicara tapi mic masih mute".
    @Published var mutedAlert = (UserDefaults.standard.object(forKey: "memoir.mutedAlert") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(mutedAlert, forKey: "memoir.mutedAlert")
            if !mutedAlert { mutedSpeech = false }
        }
    }
    @Published var shortcutsEnabled = (UserDefaults.standard.object(forKey: "memoir.shortcuts") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(shortcutsEnabled, forKey: "memoir.shortcuts")
            applyHotKeys()
        }
    }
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
    @Published var detailMarkers: [Marker] = []
    @Published var trimming = false
    @Published var trimStart: Double = 0
    @Published var trimEnd: Double = 0
    @Published var trimBusy = false
    private(set) var detailPlayer: AVPlayer?
    private var detailObserver: Any?
    @Published var library: [RecordingFile] = []
    @Published var libraryFilter: LibraryFilter = .semua
    @Published var librarySearch = ""
    @Published var playingURL: URL?
    @Published var playProgress: Double = 0
    private var player: AVAudioPlayer?
    private var playTimer: Timer?

    /// Gambar live dari yang sedang direkam (PiP).
    @Published var preview: NSImage?
    @Published var isMuted = false
    @Published var elapsed: TimeInterval = 0
    @Published var message: String?

    // Sumber rekaman mode Meeting
    @Published var displays: [DisplayItem] = []
    @Published var apps: [AppItem] = []
    @Published var selectedSource: SourceID?
    @Published var pickerTab: PickerTab = .apps
    /// Aplikasi yang sedang dibuka (menampilkan jendela & tabnya).
    @Published var openedApp: pid_t?
    /// Thumbnail live per sumber (kunci: `thumbKey`).
    @Published var thumbnails: [String: NSImage] = [:]
    /// Tab per browser (bundle ID), dikirim ekstensi Memoir lewat bridge.
    @Published var browserTabs: [String: [BrowserTab]] = [:]
    /// Status sambungan ke ekstensi, ditampilkan di notch untuk diagnosis.
    @Published var bridgeInfo: [String] = []
    /// Petunjuk saat menunggu konfirmasi di Chrome.
    @Published var waitingHint = ""
    /// Ikon browser yang diminta mengonfirmasi rekaman tab (tampil di notch saat menunggu).
    @Published var waitingBrowserIcon: NSImage?
    @Published var lastFile: URL?
    @Published var lastFiles: [URL] = []

    // Voice memo
    @Published var mics: [MicDevice] = []
    @Published var selectedMicIDs: [String] = UserDefaults.standard.stringArray(forKey: "memoir.selectedMics") ?? [] {
        didSet { UserDefaults.standard.set(selectedMicIDs, forKey: "memoir.selectedMics") }
    }
    @Published var memoOutput: MemoOutput = MemoOutput(rawValue: UserDefaults.standard.string(forKey: "memoir.memoOutput") ?? "") ?? .gabung {
        didSet { UserDefaults.standard.set(memoOutput.rawValue, forKey: "memoir.memoOutput") }
    }
    @Published var isPaused = false
    /// Naik tiap kali daftar mic dipindai ulang (untuk animasi tombol refresh).
    @Published var micScanID = 0
    let meter = AudioLevel()
    let network = NetworkMonitor()

    // Diisi oleh NotchController.
    @Published var expanded = false
    @Published var hasNotch = false
    @Published var notchSize = CGSize(width: 190, height: 32)

    /// Mode dari rekaman yang sedang berjalan.
    private(set) var activeMode: RecordingMode = .tab
    /// Apakah rekaman yang sedang berjalan cuma audio.
    private(set) var activeAudioOnly = false
    /// Apakah rekaman yang sedang berjalan memakai mic (untuk tombol mute).
    private(set) var activeUsesMic = false
    private let engine = CaptureEngine()
    private var timer: Timer?
    private var startDate = Date()
    private var rawURL: URL?
    private var finalURL: URL?
    private var stopCompletions: [() -> Void] = []
    private var pausedTotal: TimeInterval = 0
    private var pauseBegan: Date?
    private var memoBase: URL?
    private var memoNames: [String] = []
    private var activeMemoOutput: MemoOutput = .gabung
    private var isStarting = false

    // Sumber & tab browser
    private var shareable: SCShareableContent?
    private let bridge = Bridge()
    private var thumbTask: Task<Void, Never>?
    private var thumbsAt = Date.distantPast

    private struct TabSession {
        let requestID: String
        let bundleID: String
        let base: URL
        let micEnabled: Bool
    }
    private var tabSession: TabSession?
    private var tabTimeout: Task<Void, Never>?
    private var tabStartedAt = Date()
    private var micOffset: Double = 0

    init() {
        bridge.onTabs = { [weak self] bundle, tabs in
            Task { @MainActor in self?.updateTabs(bundle: bundle, tabs: tabs) }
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
                self.preview = NSImage(data: data)
            }
        }
        bridge.start()
        engine.onMutedSpeech = { [weak self] on in
            Task { @MainActor in
                guard let self else { return }
                self.mutedSpeech = on && self.mutedAlert && self.phase == .recording
            }
        }
        hotKeys.onAction = { [weak self] action in
            Task { @MainActor in self?.handleHotKey(action) }
        }
        applyHotKeys()
        refreshBridgeInfo()
        engine.onPreview = { [weak self] image in
            Task { @MainActor in
                guard let self, self.phase == .recording, self.showsPreview else { return }
                self.preview = NSImage(cgImage: image, size: .zero)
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
        engine.onLevel = { [weak self] raw in
            Task { @MainActor in self?.applyLevel(raw, from: "engine") }
        }
        // Tab Chrome: suara tab dihitung di ekstensi, supaya gelombang ikut suara meeting, bukan cuma mic.
        bridge.onLevel = { [weak self] requestID, raw in
            Task { @MainActor in
                guard let self, self.tabSession?.requestID == requestID else { return }
                self.applyLevel(raw, from: "tab")
            }
        }
        engine.onInterrupted = { [weak self] in
            Task { @MainActor in
                guard let self, self.phase == .recording else { return }
                self.stop()
                self.message = "Rekaman berhenti: jendela ditutup atau izin dicabut."
            }
        }
    }

    /// Gelombang: naik cepat, turun pelan, supaya gerakannya enak dilihat. Sumber: mic, audio internal, tab.
    /// Level terakhir per sumber ("engine" = mic/audio internal, "tab" = suara tab dari ekstensi).
    private var levels: [String: (value: Float, at: CFAbsoluteTime)] = [:]

    private func applyLevel(_ raw: Float, from source: String) {
        let now = CFAbsoluteTimeGetCurrent()
        levels[source] = (raw, now)
        // Ambil yang paling keras dari sumber yang masih aktif (kiriman < 0,25 detik lalu).
        let peak = levels.values.filter { now - $0.at < 0.25 }.map(\.value).max() ?? 0
        let target: Float = (phase == .recording && !isPaused) ? peak : 0
        let current = meter.value
        meter.value = target > current ? target : current * 0.75 + target * 0.25
    }

    // MARK: - Ukuran notch

    var topInset: CGFloat { hasNotch ? notchSize.height : 8 }

    /// Sedang merekam video di Online -> tampilkan PiP.
    var showsPreview: Bool {
        (phase == .recording || phase == .saving) && activeMode == .tab && !activeAudioOnly
    }

    var collapsedSize: CGSize {
        if hasNotch {
            let wings: CGFloat = phase == .idle ? 0 : (showsPreview ? 200 : 150)
            return CGSize(width: notchSize.width + wings, height: notchSize.height)
        }
        if phase == .idle { return CGSize(width: 140, height: 7) }
        return CGSize(width: showsPreview ? 230 : 180, height: 24)
    }

    var expandedSize: CGSize {
        let body: CGFloat
        switch phase {
        case .idle where showingLibrary || showingSettings:
            body = 556   // setinggi halaman Online
        case .idle:
            switch mode {
            case .tab: body = 556
            case .systemAudio: body = 222
            case .voiceMemo: body = 222 + 36 + micListHeight + (selectedMicIDs.count > 1 ? 30 : 0)
            }
        case .waiting: body = 196
        case .recording, .saving:
            body = 150 + (mutedSpeech ? 42 : 0) + (showsPreview ? 214 : 0)
        }
        return CGSize(width: 420, height: body + topInset)
    }

    var micListHeight: CGFloat { CGFloat(min(max(mics.count, 1), 4)) * 29 + 6 }

    var elapsedText: String {
        let t = Int(elapsed)
        return t >= 3600
            ? String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
            : String(format: "%02d:%02d", t / 60, t % 60)
    }

    // MARK: - Folder

    static var recordingsDir: URL {
        let base = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies")
        let dir = base.appendingPathComponent("Memoir", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Daftar rekaman

    func reloadLibrary() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: Self.recordingsDir,
                                                                 includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        let exts: Set<String> = ["m4a", "mp4", "mov", "webm", "mp3", "wav", "aac"]
        let files = urls.compactMap { url -> RecordingFile? in
            guard exts.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true
            else { return nil }
            return RecordingFile(url: url, date: values.contentModificationDate ?? .distantPast,
                                 size: Int64(values.fileSize ?? 0), duration: nil,
                                 markerCount: MarkerStore.count(for: url))
        }
        .sorted { $0.date > $1.date }
        library = Array(files.prefix(100))

        // Durasi dibaca belakangan supaya daftar langsung tampil.
        let pending = library
        Task {
            for file in pending where file.url.pathExtension.lowercased() != "webm" {
                guard let time = try? await AVURLAsset(url: file.url).load(.duration), time.seconds.isFinite,
                      let index = library.firstIndex(where: { $0.url == file.url }) else { continue }
                library[index].duration = time.seconds
            }
        }
    }

    var filteredLibrary: [RecordingFile] {
        let byType: [RecordingFile]
        switch libraryFilter {
        case .semua: byType = library
        case .audio: byType = library.filter(\.isAudio)
        case .video: byType = library.filter { !$0.isAudio }
        }
        let query = librarySearch.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return byType }
        return byType.filter {
            $0.url.lastPathComponent.localizedCaseInsensitiveContains(query)
        }
    }

    /// Pindahkan file ke Trash (masih bisa dikembalikan dari Trash).
    func delete(_ file: RecordingFile) {
        if playingURL == file.url { stopPlayback() }
        if openedRecording?.url == file.url { openedRecording = nil }
        do {
            try FileManager.default.trashItem(at: file.url, resultingItemURL: nil)
            try? FileManager.default.trashItem(at: MarkerStore.url(for: file.url), resultingItemURL: nil)
            library.removeAll { $0.url == file.url }
            lastFiles.removeAll { $0 == file.url }
            message = "Dipindah ke Trash: \(file.url.lastPathComponent)"
        } catch {
            message = "Gagal menghapus \(file.url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    /// Audio diputar langsung di notch; video dibuka di aplikasi bawaan.
    func togglePlay(_ file: RecordingFile) {
        if playingURL == file.url { stopPlayback(); return }
        stopPlayback()
        guard file.isAudio, let audio = try? AVAudioPlayer(contentsOf: file.url) else {
            NSWorkspace.shared.open(file.url)
            return
        }
        player = audio
        audio.play()
        playingURL = file.url
        playProgress = 0
        playTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickPlayback() }
        }
    }

    private func tickPlayback() {
        guard let audio = player else { return }
        if !audio.isPlaying { stopPlayback(); return }
        playProgress = audio.duration > 0 ? audio.currentTime / audio.duration : 0
    }

    func stopPlayback() {
        player?.stop()
        player = nil
        playTimer?.invalidate()
        playTimer = nil
        playingURL = nil
        playProgress = 0
    }

    // MARK: - Detail rekaman: player, penanda, potong

    /// Format yang bisa diputar & dipotong AVFoundation (WebM tidak).
    static func isPlayable(_ url: URL) -> Bool {
        ["mp4", "mov", "m4a", "mp3", "wav", "aac"].contains(url.pathExtension.lowercased())
    }

    /// Player hanya dibuat saat detail dibuka, dan dilepas saat ditutup (tidak makan RAM saat idle).
    private func setupDetailPlayer() {
        if let detailObserver { detailPlayer?.removeTimeObserver(detailObserver) }
        detailObserver = nil
        detailPlayer?.pause()
        detailPlayer = nil
        detailTime = 0
        detailDuration = 0
        detailPlaying = false
        trimming = false
        detailMarkers = []

        guard let file = openedRecording else { return }
        stopPlayback()
        detailMarkers = MarkerStore.load(for: file.url)
        guard Self.isPlayable(file.url) else { return }

        let player = AVPlayer(url: file.url)
        detailPlayer = player
        detailObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) {
            [weak self] time in
            Task { @MainActor in
                guard let self, self.detailPlayer === player else { return }
                self.detailTime = time.seconds.isFinite ? time.seconds : 0
                self.detailPlaying = player.rate != 0
            }
        }
        Task {
            guard let duration = try? await AVURLAsset(url: file.url).load(.duration), duration.seconds.isFinite,
                  self.detailPlayer === player else { return }
            self.detailDuration = duration.seconds
            self.trimStart = 0
            self.trimEnd = duration.seconds
        }
    }

    func toggleDetailPlay() {
        guard let player = detailPlayer else { return }
        if player.rate != 0 {
            player.pause()
        } else {
            if detailDuration > 0, detailTime >= detailDuration - 0.1 { seekDetail(to: 0) }
            player.play()
        }
        detailPlaying = player.rate != 0
    }

    func seekDetail(to seconds: Double) {
        let target = min(max(seconds, 0), max(detailDuration, 0))
        detailTime = target
        detailPlayer?.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                           toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Lompat ke penanda lalu putar.
    func jump(to marker: Marker) {
        seekDetail(to: marker.time)
        detailPlayer?.play()
        detailPlaying = true
    }

    /// Simpan potongan [trimStart, trimEnd]. `replace` = ganti file asli (yang asli masuk Trash).
    func saveTrim(replace: Bool) {
        guard let file = openedRecording, !trimBusy, trimEnd - trimStart >= 1 else { return }
        trimBusy = true
        detailPlayer?.pause()
        let start = trimStart, end = trimEnd
        let markers = detailMarkers
        Task {
            let fm = FileManager.default
            let ext = file.url.pathExtension
            let name = file.url.deletingPathExtension().lastPathComponent
            let temp = fm.temporaryDirectory.appendingPathComponent("memoir-trim-\(UUID().uuidString).\(ext)")
            do {
                try await PostProcessor.trim(file.url, start: start, end: end, to: temp)
                var dest = file.url.deletingLastPathComponent().appendingPathComponent("\(name) (potong).\(ext)")
                if replace {
                    try fm.trashItem(at: file.url, resultingItemURL: nil)
                    try? fm.trashItem(at: MarkerStore.url(for: file.url), resultingItemURL: nil)
                    dest = file.url
                } else {
                    var n = 2
                    while fm.fileExists(atPath: dest.path) {
                        dest = file.url.deletingLastPathComponent().appendingPathComponent("\(name) (potong \(n)).\(ext)")
                        n += 1
                    }
                }
                try fm.moveItem(at: temp, to: dest)
                // Penanda ikut digeser ke waktu baru.
                let shifted = markers.filter { $0.time >= start && $0.time <= end }
                    .map { Marker(id: $0.id, time: $0.time - start, label: $0.label) }
                MarkerStore.save(shifted, for: dest)
                message = replace ? "Dipotong: \(dest.lastPathComponent) (aslinya di Trash)" : "Tersimpan: \(dest.lastPathComponent)"
                trimBusy = false
                reloadLibrary()
                openedRecording = library.first { $0.url == dest }
            } catch {
                try? fm.removeItem(at: temp)
                message = "Gagal memotong: \(error.localizedDescription)"
                trimBusy = false
            }
        }
    }

    func reveal(_ file: RecordingFile) {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }

    func openFolder() {
        let existing = lastFiles.filter { FileManager.default.fileExists(atPath: $0.path) }
        if !existing.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(existing)
        } else {
            NSWorkspace.shared.open(Self.recordingsDir)
        }
    }

    // MARK: - Sumber rekaman (layar / aplikasi / jendela / tab)

    private static let screenPermissionMessage =
        "Izinkan Memoir di System Settings → Privacy & Security → Screen & System Audio Recording, lalu buka ulang Memoir."

    func refreshSources(promptIfNeeded: Bool = false) {
        refreshBridgeInfo()
        if !promptIfNeeded && !CGPreflightScreenCaptureAccess() {
            displays = []
            apps = []
            message = Self.screenPermissionMessage
            return
        }
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
                self.shareable = content
                let me = Bundle.main.bundleIdentifier

                self.displays = content.displays.enumerated().map { index, display in
                    DisplayItem(id: display.displayID, name: Self.displayName(display, index: index), display: display)
                }

                var byPID: [pid_t: (app: SCRunningApplication, windows: [WindowItem])] = [:]
                for w in content.windows {
                    guard let app = w.owningApplication, Self.isShareable(w, app: app, me: me) else { continue }
                    var entry = byPID[app.processID] ?? (app: app, windows: [])
                    if let title = w.title, !title.isEmpty {
                        entry.windows.append(WindowItem(id: w.windowID, title: title, appName: app.applicationName, window: w))
                    }
                    byPID[app.processID] = entry
                }
                self.apps = byPID.map { pid, entry in
                    AppItem(id: pid,
                            name: entry.app.applicationName,
                            bundleID: entry.app.bundleIdentifier,
                            icon: NSRunningApplication(processIdentifier: pid)?.icon,
                            app: entry.app,
                            windows: entry.windows.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
                }
                .sorted { a, b in
                    let ab = Browsers.matches(a.bundleID), bb = Browsers.matches(b.bundleID)
                    if ab != bb { return ab }
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }

                if let opened = self.openedApp, !self.apps.contains(where: { $0.id == opened }) {
                    self.openedApp = nil
                }
                self.pruneThumbnails()
                self.refreshThumbnails()
                if let selected = self.selectedSource, !self.isAvailable(selected) { self.selectedSource = nil }
            } catch {
                self.displays = []
                self.apps = []
                self.message = Self.screenPermissionMessage
            }
        }
    }

    /// Tombol "Hubungkan": daftar ulang Memoir ke browser & buka ulang sambungan.
    func reconnectBridge() {
        defer { refreshBridgeInfo() }
        if bridge.restart() {
            message = "Memoir sudah siap. Sekarang klik ikon Memoir di toolbar browser, lalu Hubungkan."
        } else {
            message = "Gagal membuka sambungan di ~/Library/Application Support/Memoir. Coba buka ulang Memoir."
        }
    }

    func refreshBridgeInfo() {
        let names = bridge.registeredIn.map { dir -> String in
            let parts = dir.split(separator: "/").map(String.init)
            return parts.last == "User Data" ? parts[0] : (parts.last ?? dir)
        }
        let conns = bridge.connectionSummary
        bridgeInfo = [
            names.isEmpty ? "Terdaftar di: belum ada browser" : "Terdaftar di: " + names.joined(separator: ", "),
            bridge.isListening ? "Sambungan Memoir: siap" : "Sambungan Memoir: gagal dibuka",
            conns.isEmpty ? "Browser tersambung: belum ada"
                : "Browser tersambung: " + conns.map { "\($0.bundleID) · \($0.tabs) tab" }.joined(separator: ", "),
        ]
    }

    /// Tab milik aplikasi ini + kunci yang dipakai bridge. Kalau bridge tidak tahu browser mana yang
    /// tersambung (bundle tidak cocok), tab dianggap milik satu-satunya browser Chromium yang terbuka.
    func tabSource(for app: AppItem) -> (key: String, tabs: [BrowserTab])? {
        if let tabs = browserTabs[app.bundleID] { return (app.bundleID, tabs) }
        guard Browsers.isChromium(app.bundleID),
              apps.filter({ Browsers.isChromium($0.bundleID) }).count == 1 else { return nil }
        let known = Set(apps.map(\.bundleID))
        guard let orphan = browserTabs.first(where: { !known.contains($0.key) }) else { return nil }
        return (orphan.key, orphan.value)
    }

    var openedAppItem: AppItem? {
        openedApp.flatMap { pid in apps.first { $0.id == pid } }
    }

    /// Komponen sistem yang punya jendela tapi bukan sesuatu yang ingin dibagikan.
    private static let hiddenBundles: Set<String> = [
        "com.apple.AutoFillPanelService", "com.apple.dock", "com.apple.WindowManager",
        "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.Spotlight",
        "com.apple.systemuiserver", "com.apple.loginwindow", "com.apple.TextInputMenuAgent",
        "com.apple.TextInputSwitcher", "com.apple.screencaptureui", "com.apple.wallpaper.agent",
        "com.apple.universalcontrol", "com.apple.UserNotificationCenter",
    ]

    /// Saringan ala pemilih screen share (Discord/Chrome/Zoom): hanya jendela aplikasi biasa
    /// (yang punya ikon di Dock), di lapisan normal, berukuran wajar, dan sedang tampil atau berjudul.
    private static func isShareable(_ window: SCWindow, app: SCRunningApplication, me: String?) -> Bool {
        let bundle = app.bundleIdentifier
        guard window.windowLayer == 0,
              window.frame.width >= 160, window.frame.height >= 120,
              bundle != me, !bundle.isEmpty, !hiddenBundles.contains(bundle)
        else { return false }
        // Aplikasi latar belakang (agen, layanan seperti AutoFill) tidak punya ikon di Dock.
        guard NSRunningApplication(processIdentifier: app.processID)?.activationPolicy == .regular else { return false }
        // Jendela tanpa judul hanya boleh bila sedang tampil (bukan jendela tersembunyi milik aplikasi).
        return !(window.title ?? "").isEmpty || window.isOnScreen
    }

    /// Aplikasi yang bisa dibuka lebih dalam: punya beberapa jendela, atau tab browser.
    func hasChildren(_ app: AppItem) -> Bool {
        tabSource(for: app) != nil || app.windows.count > 1 || Browsers.isChromium(app.bundleID)
    }

    /// Teks ringkas untuk sumber yang sedang dipilih.
    var selectionLabel: String? {
        guard let source = selectedSource else { return nil }
        switch source {
        case .display(let id):
            return displays.first { $0.id == id }.map { "Layar penuh · \($0.name)" }
        case .app(let pid):
            return apps.first { $0.id == pid }.map { "Seluruh aplikasi · \($0.name)" }
        case .window(let wid):
            return apps.flatMap(\.windows).first { $0.id == wid }.map { "Jendela · \($0.title)" }
        case .tab(let bundle, let tabID):
            return browserTabs[bundle]?.first { $0.id == tabID }.map { "Tab · \($0.title)" }
        }
    }

    static func thumbKey(_ source: SourceID) -> String { String(describing: source) }

    /// Buang gambar milik layar/aplikasi/jendela yang sudah tidak ada, supaya memori tidak menumpuk.
    private func pruneThumbnails() {
        var alive = Set(displays.map { Self.thumbKey(.display($0.id)) })
        for app in apps {
            alive.insert(Self.thumbKey(.app(app.id)))
            for window in app.windows { alive.insert(Self.thumbKey(.window(window.id))) }
        }
        let dead = thumbnails.keys.filter { !alive.contains($0) }
        for key in dead { thumbnails[key] = nil }
    }

    func thumbnail(_ source: SourceID) -> NSImage? { thumbnails[Self.thumbKey(source)] }

    /// Ambil gambar kecil tiap layar & jendela (macOS 14+). Dibatasi supaya tidak terus-menerus.
    private func refreshThumbnails() {
        guard #available(macOS 14.0, *) else { return }
        guard Date().timeIntervalSince(thumbsAt) > 1.5 else { return }
        thumbsAt = Date()
        thumbTask?.cancel()
        let displays = self.displays
        let apps = self.apps
        let me = shareable?.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier } ?? []
        thumbTask = Task {
            for item in displays {
                if Task.isCancelled { return }
                let filter = SCContentFilter(display: item.display, excludingApplications: me, exceptingWindows: [])
                let size = CGSize(width: item.display.width, height: item.display.height)
                if let image = await Self.snapshot(filter, size: size) {
                    thumbnails[Self.thumbKey(.display(item.id))] = image
                }
            }
            for app in apps {
                for window in app.windows {
                    if Task.isCancelled { return }
                    let filter = SCContentFilter(desktopIndependentWindow: window.window)
                    if let image = await Self.snapshot(filter, size: window.window.frame.size) {
                        thumbnails[Self.thumbKey(.window(window.id))] = image
                    }
                }
                // Kartu aplikasi memakai gambar jendela terbesarnya.
                if let biggest = Self.biggestWindow(app), let image = thumbnails[Self.thumbKey(.window(biggest.id))] {
                    thumbnails[Self.thumbKey(.app(app.id))] = image
                }
            }
        }
    }

    @available(macOS 14.0, *)
    private static func snapshot(_ filter: SCContentFilter, size: CGSize) async -> NSImage? {
        guard size.width > 1, size.height > 1 else { return nil }
        let config = SCStreamConfiguration()
        let width = 360.0
        config.width = Int(width)
        config.height = max(Int(width * size.height / size.width), 2)
        config.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    private static func biggestWindow(_ app: AppItem) -> WindowItem? {
        app.windows.max {
            $0.window.frame.width * $0.window.frame.height < $1.window.frame.width * $1.window.frame.height
        }
    }

    func isAvailable(_ source: SourceID) -> Bool {
        switch source {
        case .display(let id): return displays.contains { $0.id == id }
        case .app(let pid): return apps.contains { $0.id == pid }
        case .window(let wid): return apps.contains { $0.windows.contains { $0.id == wid } }
        case .tab(let bundle, let tabID): return browserTabs[bundle]?.contains { $0.id == tabID } ?? false
        }
    }

    private func updateTabs(bundle: String, tabs: [BrowserTab]?) {
        defer { refreshBridgeInfo() }
        if let tabs {
            browserTabs[bundle] = tabs.sorted { ($0.windowID, $0.index) < ($1.windowID, $1.index) }
        } else {
            browserTabs[bundle] = nil
        }
        if let selected = selectedSource, case .tab = selected, !isAvailable(selected) {
            selectedSource = nil
        }
    }

    private static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }
    }

    private static func displayName(_ display: SCDisplay, index: Int) -> String {
        screen(for: display.displayID)?.localizedName ?? "Layar \(index + 1)"
    }

    /// Layar tempat jendela terbesar aplikasi berada.
    private func display(for app: AppItem) -> SCDisplay? {
        if let frame = Self.biggestWindow(app)?.window.frame {
            let mid = CGPoint(x: frame.midX, y: frame.midY)
            if let hit = displays.first(where: { $0.display.frame.contains(mid) }) { return hit.display }
        }
        return displays.first?.display
    }

    /// Filter + ukuran (point) + skala, dengan skala diturunkan sesuai pilihan resolusi.
    private func captureFilter(for source: SourceID) -> (SCContentFilter, CGSize, CGFloat)? {
        guard let native = nativeCaptureFilter(for: source) else { return nil }
        let (filter, size, scale) = native
        guard let maxHeight = resolution.maxHeight, size.height * scale > maxHeight else { return native }
        return (filter, size, maxHeight / max(size.height, 1))
    }

    /// Filter ScreenCaptureKit + ukuran (point) + skala asli untuk sumber video.
    private func nativeCaptureFilter(for source: SourceID) -> (SCContentFilter, CGSize, CGFloat)? {
        let maxScale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        switch source {
        case .display(let id):
            guard let item = displays.first(where: { $0.id == id }) else { return nil }
            // Semua jendela Memoir (termasuk kilatan border penanda) tidak ikut terekam.
            // Bila diaktifkan di Pengaturan, hanya panel notch yang dikecualikan sehingga ikut terekam.
            let me = shareable?.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier } ?? []
            var notch: [SCWindow] = []
            if notchInRecording, notchWindowID != 0, let windows = shareable?.windows {
                notch = windows.filter { $0.windowID == notchWindowID }
            }
            let filter = SCContentFilter(display: item.display, excludingApplications: me, exceptingWindows: notch)
            let size = CGSize(width: item.display.width, height: item.display.height)
            return (filter, size, Self.screen(for: id)?.backingScaleFactor ?? maxScale)
        case .app(let pid):
            guard let item = apps.first(where: { $0.id == pid }), let target = display(for: item) else { return nil }
            let filter = SCContentFilter(display: target, including: [item.app], exceptingWindows: [])
            let size = CGSize(width: target.width, height: target.height)
            return (filter, size, Self.screen(for: target.displayID)?.backingScaleFactor ?? maxScale)
        case .window(let wid):
            guard let item = apps.flatMap(\.windows).first(where: { $0.id == wid }) else { return nil }
            return (SCContentFilter(desktopIndependentWindow: item.window), item.window.frame.size, maxScale)
        case .tab:
            return nil
        }
    }

    // MARK: - Mikrofon

    func refreshMics() {
        let defaultUID = AudioDevices.defaultInputUID()
        var found = AudioDevices.inputs().map {
            MicDevice(id: $0.uid, name: $0.name, icon: AudioDevices.icon(for: $0), isDefault: $0.uid == defaultUID)
        }
        // Cadangan bila Core Audio tidak mengembalikan apa pun.
        if found.isEmpty, let mic = AVCaptureDevice.default(for: .audio) {
            found = [MicDevice(id: mic.uniqueID, name: mic.localizedName, isDefault: true)]
        }
        // Mic default sistem paling atas.
        mics = found.sorted { ($0.isDefault ? 0 : 1, $0.name) < ($1.isDefault ? 0 : 1, $1.name) }
        micScanID += 1

        // Buang pilihan yang perangkatnya sudah tidak ada; kalau kosong, pakai mic default sistem.
        let available = Set(mics.map(\.id))
        let kept = selectedMicIDs.filter { available.contains($0) }
        if kept.isEmpty {
            let fallback = mics.first(where: \.isDefault)?.id
            let id = fallback.flatMap { available.contains($0) ? $0 : nil } ?? mics.first?.id
            selectedMicIDs = id.map { [$0] } ?? []
        } else if kept != selectedMicIDs {
            selectedMicIDs = kept
        }
    }

    /// Pindai ulang, lalu kembali ke satu mic saja: mic default sistem.
    func resetMics() {
        guard phase == .idle else { return }
        refreshMics()
        if let id = mics.first(where: \.isDefault)?.id ?? mics.first?.id {
            selectedMicIDs = [id]
        }
    }

    func toggleMic(_ id: String) {
        guard phase == .idle else { return }
        if let i = selectedMicIDs.firstIndex(of: id) {
            guard selectedMicIDs.count > 1 else { return }   // minimal satu mic
            selectedMicIDs.remove(at: i)
        } else {
            selectedMicIDs.append(id)
        }
    }

    func togglePause() {
        guard phase == .recording else { return }
        isPaused.toggle()
        engine.setPaused(isPaused)
        // Tab browser: rekamannya ada di ekstensi, jeda juga di sana.
        if let session = tabSession { bridge.setPaused(isPaused, requestID: session.requestID) }
        if isPaused {
            pauseBegan = Date()
        } else if let began = pauseBegan {
            pausedTotal += Date().timeIntervalSince(began)
            pauseBegan = nil
        }
    }

    // MARK: - Penanda momen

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
        markFlashTask?.cancel()
        markFlashTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            self?.markFlash = nil
        }
    }

    /// Beri label pada penanda terakhir (mis. "Keputusan", "Action Item").
    func labelLastMarker(_ label: String) {
        guard !markers.isEmpty else { return }
        markers[markers.count - 1].label = label
    }

    // MARK: - Shortcut global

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
            case .waiting, .recording: stop()
            case .saving: break
            }
        case .togglePause:
            if phase == .recording { togglePause() }
        case .toggleMute:
            if phase == .recording, activeUsesMic { toggleMute() }
        case .mark:
            addMarker()
        }
    }

    // MARK: - Nama file dari konteks

    /// Judul tab/jendela/aplikasi yang aman dipakai sebagai nama file.
    private func contextTitle(for source: SourceID?) -> String? {
        guard let source else { return nil }
        let raw: String?
        switch source {
        case .display: raw = nil
        case .app(let pid): raw = apps.first { $0.id == pid }?.name
        case .window(let wid): raw = apps.flatMap(\.windows).first { $0.id == wid }?.title
        case .tab(let bundle, let tabID): raw = browserTabs[bundle]?.first { $0.id == tabID }?.title
        }
        guard var title = raw else { return nil }
        title = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        title = title.components(separatedBy: .newlines).joined(separator: " ")
        title = title.split(separator: " ").joined(separator: " ")
        if title.count > 60 { title = String(title.prefix(60)).trimmingCharacters(in: .whitespaces) + "…" }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return title.isEmpty ? nil : title
    }

    // MARK: - Rekam

    func toggleMute() {
        isMuted.toggle()
        engine.setMuted(isMuted)
        MuteSound.play(muted: isMuted)
        if !isMuted { mutedSpeech = false }
    }

    func start() {
        guard phase == .idle, !isStarting else { return }
        isStarting = true
        let mode = self.mode
        message = nil
        showingLibrary = false

        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        // Nama file otomatis dari judul tab/jendela/aplikasi (bila diaktifkan).
        let titleSuffix = (mode == .tab && autoName) ? (contextTitle(for: selectedSource).map { " · " + $0 } ?? "") : ""
        let base = "Memoir \(stamp.string(from: Date()))" + titleSuffix
        let dir = Self.recordingsDir

        Task {
            defer { isStarting = false }
            do {
                // Online: mic hanya bila tombol mic dinyalakan. Offline: selalu.
                let wantsMic = mode == .tab ? onlineMic : mode.usesMic
                var micGranted = false
                if wantsMic {
                    micGranted = await AVCaptureDevice.requestAccess(for: .audio)
                }
                activeUsesMic = micGranted

                let source: CaptureSource
                let output: URL
                switch mode {
                case .tab:
                    guard let selected = selectedSource, isAvailable(selected) else {
                        message = "Pilih dulu layar, aplikasi, jendela, atau tab yang mau direkam."
                        return
                    }
                    let onlyAudio = audioOnly
                    if case .tab(let bundleID, let tabID) = selected {
                        requestTab(bundleID: bundleID, tabID: tabID, base: dir.appendingPathComponent(base),
                                   micEnabled: micGranted, audioOnly: onlyAudio)
                        return
                    }
                    guard let capture = captureFilter(for: selected) else {
                        message = "Sumber tidak ditemukan lagi. Tekan ↻ lalu pilih ulang."
                        return
                    }
                    source = onlyAudio
                        ? .audio(capture.0, includeMic: micGranted)
                        : .video(capture.0, pointSize: capture.1, scale: capture.2, includeMic: micGranted)
                    output = FileManager.default.temporaryDirectory
                        .appendingPathComponent("memoir-\(UUID().uuidString).mov")
                    rawURL = output
                    finalURL = dir.appendingPathComponent(base + (onlyAudio ? " (audio).m4a" : ".mp4"))
                    activeAudioOnly = onlyAudio
                    if wantsMic && !micGranted { message = "Mic tidak diizinkan — merekam tanpa suara Anda." }
                case .systemAudio:
                    source = .systemAudio
                    output = dir.appendingPathComponent(base + " (audio).m4a")
                case .voiceMemo:
                    guard micGranted else {
                        message = "Izinkan mikrofon untuk Memoir di System Settings → Privacy & Security → Microphone."
                        return
                    }
                    let ids = selectedMicIDs.filter { id in mics.contains { $0.id == id } }
                    guard !ids.isEmpty else {
                        message = "Pilih minimal satu mikrofon."
                        return
                    }
                    source = .microphones(ids)
                    output = FileManager.default.temporaryDirectory
                        .appendingPathComponent("memoir-\(UUID().uuidString).mov")
                    rawURL = output
                    memoBase = dir.appendingPathComponent(base)
                    memoNames = ids.map { id in mics.first { $0.id == id }?.name ?? "Mic" }
                    activeMemoOutput = memoOutput
                    isMuted = false
                }

                engine.setMuted(isMuted)
                preview = nil
                if mode != .tab { activeAudioOnly = false }
                try await engine.start(source: source, outputURL: output)

                activeMode = mode
                beginRecordingClock()
            } catch {
                phase = .idle
                message = mode == .voiceMemo
                    ? "Gagal mulai merekam: \(error.localizedDescription)"
                    : "Gagal mulai merekam. Pastikan izin Screen & System Audio Recording aktif. (\(error.localizedDescription))"
            }
        }
    }

    private func beginRecordingClock() {
        markers = []
        markFlash = nil
        mutedSpeech = false
        isPaused = false
        pausedTotal = 0
        pauseBegan = nil
        startDate = Date()
        elapsed = 0
        phase = .recording
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.phase == .recording, !self.isPaused else { return }
                self.elapsed = Date().timeIntervalSince(self.startDate) - self.pausedTotal
            }
        }
    }

    func stop(completion: (() -> Void)? = nil) {
        if let completion { stopCompletions.append(completion) }

        // Masih menunggu konfirmasi di Chrome: batalkan.
        if phase == .waiting {
            if let session = tabSession { bridge.cancel(requestID: session.requestID) }
            endTabSession(message: "Rekam tab dibatalkan.")
            return
        }
        guard phase == .recording else {
            if phase == .idle { flushStopCompletions() }
            return
        }
        phase = .saving
        timer?.invalidate()
        timer = nil
        let mode = activeMode

        isPaused = false
        pauseBegan = nil
        meter.value = 0

        // Tab browser: minta ekstensi berhenti; hasilnya datang lewat handleTabFinished.
        if let session = tabSession {
            bridge.stop(requestID: session.requestID)
            tabTimeout?.cancel()
            tabTimeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled, let self else { return }
                // Browser tidak menjawab: simpan potongan yang sudah diterima.
                self.bridge.abort(requestID: session.requestID)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                // Bridge pun tidak punya rekamannya lagi: tetap kembalikan notch ke keadaan normal.
                if self.tabSession?.requestID == session.requestID, self.phase == .saving {
                    self.handleTabFinished(requestID: session.requestID, file: nil, ext: "webm",
                                           error: "Browser tidak merespons saat menyimpan.")
                }
            }
            return
        }

        Task {
            let raw = await engine.stop()
            var files: [URL] = []
            if let raw {
                switch mode {
                case .tab:
                    if let finalURL, activeAudioOnly {
                        files = [await PostProcessor.finalizeAudio(raw: raw, final: finalURL)]
                    } else if let finalURL {
                        files = [await PostProcessor.finalize(raw: raw, final: finalURL)]
                    } else { files = [raw] }
                case .voiceMemo:
                    if let memoBase {
                        files = await PostProcessor.finalizeMemo(raw: raw, base: memoBase,
                                                                 names: memoNames, output: activeMemoOutput)
                    } else { files = [raw] }
                case .systemAudio:
                    files = [raw]
                }
            }
            report(files)
            finishToIdle()
        }
    }

    private func report(_ files: [URL], note: String? = nil) {
        lastFiles = files
        lastFile = files.first
        if !markers.isEmpty { files.forEach { MarkerStore.save(markers, for: $0) } }
        switch files.count {
        case 0: message = "Rekaman kosong: tidak ada gambar/suara yang diterima, jadi tidak ada file yang disimpan."
        case 1: message = "Tersimpan: \(files[0].lastPathComponent)"
        default: message = "Tersimpan \(files.count) file: " + files.map(\.lastPathComponent).joined(separator: ", ")
        }
        if let note, !note.isEmpty { message = (message ?? "") + " " + note }
    }

    // MARK: - Rekam tab browser (lewat ekstensi Chrome)

    private static let iconHint =
        "Tab sudah dibuka di Chrome. Klik ikon Memoir yang berkedip oranye di toolbar Chrome, lalu tekan Rekam."

    private static func browserIcon(bundleID: String) -> NSImage? {
        if let icon = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.icon { return icon }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    private func requestTab(bundleID: String, tabID: Int, base: URL, micEnabled: Bool, audioOnly: Bool) {
        let requestID = UUID().uuidString
        let part = FileManager.default.temporaryDirectory.appendingPathComponent("memoir-tab-\(requestID).part")
        guard bridge.requestCapture(bundleID: bundleID, tabID: tabID, requestID: requestID,
                                    fileURL: part, audioOnly: audioOnly,
                                    maxHeight: resolution.tabMaxHeight) else {
            message = "Browser belum tersambung ke Memoir. Pastikan ekstensi Memoir aktif, lalu coba lagi."
            return
        }
        tabSession = TabSession(requestID: requestID, bundleID: bundleID, base: base, micEnabled: micEnabled)
        activeMode = .tab
        activeAudioOnly = audioOnly
        preview = nil
        waitingHint = Self.iconHint
        waitingBrowserIcon = Self.browserIcon(bundleID: bundleID)
        phase = .waiting
        // Bawa browser ke depan supaya popup konfirmasi terlihat.
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?
            .activate(options: [.activateIgnoringOtherApps])
    }

    private func handleTabStatus(_ status: Bridge.Status) {
        guard let session = tabSession, session.requestID == status.requestID else { return }
        switch status.state {
        case "confirm":
            waitingHint = Self.iconHint
        case "recording":
            guard phase == .waiting else { return }
            beginRecordingClock()
            tabStartedAt = Date()
            micOffset = 0
            if session.micEnabled { Task { await startTabMic(requestID: session.requestID) } }
        case "cancelled":
            endTabSession(message: "Rekam tab dibatalkan.")
        case "error":
            endTabSession(message: status.message ?? "Gagal merekam tab.")
        default:
            break
        }
    }

    /// Mic Anda direkam Memoir sendiri, lalu digabung dengan rekaman tab saat disimpan.
    private func startTabMic(requestID: String) async {
        guard let mic = AVCaptureDevice.default(for: .audio) else {
            message = "Mic tidak ditemukan — merekam tab tanpa suara Anda."
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("memoir-mic-\(UUID().uuidString).mov")
        engine.setMuted(isMuted)
        do {
            try await engine.start(source: .microphones([mic.uniqueID]), outputURL: url)
            micOffset = Date().timeIntervalSince(tabStartedAt)
        } catch {
            message = "Mic gagal dipakai — merekam tab tanpa suara Anda."
            return
        }
        // Rekaman tab keburu selesai saat mic baru menyala.
        if tabSession?.requestID != requestID { _ = await engine.stop() }
    }

    private func handleTabFinished(requestID: String, file: URL?, ext: String, error: String?) {
        guard let session = tabSession, session.requestID == requestID else {
            if let file { try? FileManager.default.removeItem(at: file) }
            return
        }
        tabTimeout?.cancel()
        tabTimeout = nil
        phase = .saving
        timer?.invalidate()
        timer = nil
        meter.value = 0

        Task {
            let mic = await engine.stop()
            let files = await PostProcessor.finalizeTab(tab: file, ext: ext, mic: mic, micOffset: micOffset, base: session.base)
            tabSession = nil
            report(files, note: error)
            finishToIdle()
        }
    }

    private func endTabSession(message text: String) {
        tabTimeout?.cancel()
        tabTimeout = nil
        tabSession = nil
        timer?.invalidate()
        timer = nil
        message = text
        finishToIdle()
    }

    /// Selesai (tersimpan, batal, atau gagal): kembali ke halaman awal dengan pilihan kosong.
    private func finishToIdle() {
        levels = [:]
        meter.value = 0
        // Semua perubahan tampilan dalam satu animasi, supaya ukuran notch dan isinya bergerak bersama.
        withAnimation(Motion.spring) {
            preview = nil
            markers = []
            markFlash = nil
            mutedSpeech = false
            isPaused = false
            selectedSource = nil
            openedApp = nil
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

/// Bunyi singkat pembeda status mute (nada turun) dan unmute (nada naik).
@MainActor
private enum MuteSound {
    private static let mutedSound = makeSound(freqs: [659.25, 440.0], fallback: "Pop")
    private static let unmutedSound = makeSound(freqs: [523.25, 659.25], fallback: "Tink")

    static func play(muted: Bool) {
        let sound = muted ? mutedSound : unmutedSound
        mutedSound?.stop()
        unmutedSound?.stop()
        sound?.play()
    }

    private static func makeSound(freqs: [Double], fallback: NSSound.Name) -> NSSound? {
        NSSound(data: chimeWAV(freqs: freqs)) ?? NSSound(named: fallback)
    }

    private static func chimeWAV(freqs: [Double]) -> Data {
        let rate = 44_100.0
        let toneSamples = Int(rate * 0.065)
        var pcm = [Int16]()
        pcm.reserveCapacity(toneSamples * freqs.count)
        for f in freqs {
            for i in 0..<toneSamples {
                let t = Double(i) / rate
                let env = sin(.pi * Double(i) / Double(toneSamples))
                let sample = sin(2 * .pi * f * t) * env * 0.22
                pcm.append(Int16(sample * Double(Int16.max)).littleEndian)
            }
        }
        var data = Data()
        func appendU32(_ v: UInt32) { var le = v.littleEndian; data.append(Data(bytes: &le, count: 4)) }
        func appendU16(_ v: UInt16) { var le = v.littleEndian; data.append(Data(bytes: &le, count: 2)) }
        let byteCount = UInt32(pcm.count * 2)
        data.append(contentsOf: "RIFF".utf8)
        appendU32(36 + byteCount)
        data.append(contentsOf: "WAVEfmt ".utf8)
        appendU32(16)
        appendU16(1)
        appendU16(1)
        appendU32(44_100)
        appendU32(88_200)
        appendU16(2)
        appendU16(16)
        data.append(contentsOf: "data".utf8)
        appendU32(byteCount)
        pcm.withUnsafeBufferPointer { buf in
            if let base = buf.baseAddress {
                data.append(UnsafeBufferPointer(start: UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self),
                                                count: Int(byteCount)))
            }
        }
        return data
    }
}
