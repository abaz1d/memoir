import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case system, indonesian, english

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return L10n.tr(id: "Sistem", en: "System")
        case .indonesian: return "Indonesia"
        case .english: return "English"
        }
    }
}

extension Notification.Name {
    static let memoirLanguageChanged = Notification.Name("memoir.languageChanged")
    static let memoirOpenSetupWizard = Notification.Name("memoir.openSetupWizard")
}

/// Katalog string terpusat untuk bahasa Indonesia & Inggris.
/// Aman dibaca dari thread mana pun tanpa bergantung pada MainActor.
enum L10n {
    private static let lock = NSLock()
    private static var _language: AppLanguage = Prefs.raw("memoir.language", default: .system)

    static var language: AppLanguage {
        get {
            lock.lock(); defer { lock.unlock() }
            return _language
        }
        set {
            lock.lock()
            _language = newValue
            lock.unlock()
        }
    }

    static var isIndonesian: Bool {
        switch language {
        case .indonesian:
            return true
        case .english:
            return false
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("id") || preferred.hasPrefix("in")
        }
    }

    static var locale: Locale {
        Locale(identifier: isIndonesian ? "id_ID" : "en_US")
    }

    static func tr(id: String, en: String) -> String {
        isIndonesian ? id : en
    }

    // MARK: - Menu Bar

    static var menuTogglePanel: String { tr(id: "Buka / Tutup Panel", en: "Show / Hide Panel") }
    static var menuOpenFolder: String { tr(id: "Buka Folder Rekaman", en: "Open Recordings Folder") }
    static var menuSetupWizard: String { tr(id: "Panduan Pengaturan…", en: "Setup Wizard…") }
    static var menuQuit: String { tr(id: "Keluar dari Memoir", en: "Quit Memoir") }

    // MARK: - Mode & Opsi Umum

    static var modeOnline: String { "Online" }
    static var modeOffline: String { "Offline" }
    static var modeOnlineHint: String {
        tr(id: "Meeting online: video + suara dari sumber yang dipilih",
           en: "Online meeting: video + audio from selected source")
    }
    static var modeOnlineAudioOnlyHint: String {
        tr(id: "Meeting online: cuma suara dari sumber yang dipilih",
           en: "Online meeting: audio only from selected source")
    }
    static var modeOfflineHint: String {
        tr(id: "Meeting tatap muka: rekam dari mikrofon",
           en: "In-person meeting: record from microphone")
    }

    static var resolutionNative: String { tr(id: "Asli", en: "Native") }
    static var resolutionHelp: String { tr(id: "Resolusi rekaman", en: "Recording resolution") }
    static var audioOnly: String { tr(id: "Audio saja", en: "Audio only") }

    static var memoMerged: String { tr(id: "Gabung", en: "Merged") }
    static var memoSeparate: String { tr(id: "Terpisah", en: "Separate") }
    static var memoBoth: String { tr(id: "Keduanya", en: "Both") }

    static var filterAll: String { tr(id: "Semua", en: "All") }
    static var filterAudio: String { "Audio" }
    static var filterVideo: String { "Video" }

    static var detailPlayTab: String { tr(id: "Putar", en: "Play") }
    static var detailTranscriptTab: String { tr(id: "Transkrip", en: "Transcript") }

    // MARK: - Pemilih Sumber (Online)

    static var appsTab: String { tr(id: "Aplikasi", en: "Apps") }
    static var displaysTab: String { tr(id: "Layar Penuh", en: "Displays") }
    static var refreshListHelp: String { tr(id: "Muat ulang daftar", en: "Refresh list") }
    static var refreshListA11y: String { tr(id: "Muat ulang daftar sumber", en: "Refresh source list") }
    static var noAppsFound: String {
        tr(id: "Tidak ada aplikasi ditemukan. Tekan ↻.",
           en: "No apps found. Press ↻.")
    }
    static var nothingSelected: String {
        tr(id: "Belum ada yang dipilih", en: "Nothing selected yet")
    }

    static func selectedDisplay(_ name: String) -> String {
        tr(id: "Layar penuh · \(name)", en: "Full display · \(name)")
    }
    static func selectedApp(_ name: String) -> String {
        tr(id: "Seluruh aplikasi · \(name)", en: "Entire app · \(name)")
    }
    static func selectedWindow(_ title: String) -> String {
        tr(id: "Jendela · \(title)", en: "Window · \(title)")
    }
    static func selectedTab(_ title: String) -> String {
        tr(id: "Tab · \(title)", en: "Tab · \(title)")
    }
    static func fallbackDisplayName(_ number: Int) -> String {
        tr(id: "Layar \(number)", en: "Display \(number)")
    }
    static func entireAppTitle(_ name: String) -> String {
        tr(id: "Seluruh \(name)", en: "All of \(name)")
    }
    static func tabCountBadge(_ count: Int) -> String {
        isIndonesian ? "\(count) tab" : (count == 1 ? "1 tab" : "\(count) tabs")
    }
    static func windowCountBadge(_ count: Int) -> String {
        isIndonesian ? "\(count) jendela" : (count == 1 ? "1 window" : "\(count) windows")
    }
    static var openBadge: String { tr(id: "Buka", en: "Open") }
    static func tabsSectionHeader(_ count: Int) -> String {
        tr(id: "Tab · \(count)", en: "Tabs · \(count)")
    }
    static func windowGroupHeader(_ index: Int, tabs: Int) -> String {
        if isIndonesian {
            return "Jendela \(index) · \(tabs) tab"
        }
        return "Window \(index) · " + (tabs == 1 ? "1 tab" : "\(tabs) tabs")
    }
    static var otherProfileHint: String {
        tr(id: "Tab dari profil browser lain belum muncul? Pasang ekstensi Memoir di profil itu juga.",
           en: "Missing tabs from another browser profile? Install the Memoir extension in that profile too.")
    }
    static var windowsSectionHeader: String { tr(id: "Jendela", en: "Windows") }
    static var singleWindowHeader: String { tr(id: "Jendela", en: "Window") }
    static var thisWindowTitle: String { tr(id: "Jendela ini", en: "This window") }
    static var recordWholeWindowTitle: String { tr(id: "Rekam seluruh jendela ini", en: "Record this whole window") }
    static var recordWholeWindowSubtitle: String {
        tr(id: "Semua aktivitas tab di jendela ini ikut terekam",
           en: "All tab activity in this window will be recorded")
    }
    static var activeBadge: String { tr(id: "AKTIF", en: "ACTIVE") }
    static func connectPrompt(_ appName: String) -> String {
        tr(id: "Tab \(appName) belum tersambung. Pastikan ekstensi Memoir (folder ChromeExtension) terpasang, lalu klik Hubungkan.",
           en: "\(appName) tabs aren't connected yet. Make sure the Memoir extension (ChromeExtension folder) is installed, then click Connect.")
    }
    static var connectButton: String { tr(id: "Hubungkan", en: "Connect") }

    // MARK: - Tombol Rekam, Menunggu & Kontrol Rekaman

    static var onlineMicOn: String { tr(id: "Mic ikut", en: "Mic on") }
    static var onlineMicOff: String { tr(id: "Mic mati", en: "Mic off") }
    static var onlineMicOnA11y: String { tr(id: "Mikrofon ikut direkam", en: "Microphone included") }
    static var onlineMicOffA11y: String { tr(id: "Mikrofon mati", en: "Microphone off") }
    static var onlineMicOnHelp: String {
        tr(id: "Mic ikut direkam — klik untuk mematikan",
           en: "Mic included — click to turn off")
    }
    static var onlineMicOffHelp: String {
        tr(id: "Mic tidak direkam — klik untuk ikut merekam suara Anda",
           en: "Mic excluded — click to include your voice")
    }

    static var startRecording: String { tr(id: "Mulai Rekam", en: "Start Recording") }
    static var stopAndSave: String { tr(id: "Selesai", en: "Finish") }
    static var pause: String { tr(id: "Jeda", en: "Pause") }
    static var resume: String { tr(id: "Lanjut", en: "Resume") }
    static var cancel: String { tr(id: "Batal", en: "Cancel") }
    static var delete: String { tr(id: "Hapus", en: "Delete") }
    static var countdownPreparing: String { tr(id: "Bersiap merekam…", en: "Get ready to record…") }
    static func countdownShort(_ seconds: Int) -> String {
        tr(id: "Mulai \(seconds)d", en: "Start \(seconds)s")
    }
    static var countdownCancelledMessage: String {
        tr(id: "Hitung mundur dibatalkan.", en: "Countdown cancelled.")
    }
    static var discardRecordingA11y: String { tr(id: "Buang rekaman", en: "Discard recording") }
    static var discardRecordingHelp: String {
        tr(id: "Hentikan & buang rekaman tanpa menyimpan",
           en: "Stop & discard recording without saving")
    }
    static var discardRecordingPrompt: String {
        tr(id: "Buang rekaman ini?", en: "Discard this recording?")
    }
    static var discardAction: String { tr(id: "Buang", en: "Discard") }
    static var recordingDiscardedMessage: String {
        tr(id: "Rekaman dihentikan dan tidak disimpan.",
           en: "Recording stopped and discarded.")
    }

    static var onlineAudioLabel: String { tr(id: "Online · audio", en: "Online · audio") }
    static var savingShort: String { tr(id: "Menyimpan", en: "Saving") }
    static var savingRecording: String { tr(id: "Menyimpan rekaman…", en: "Saving recording…") }
    static func checkBrowser(_ browser: String) -> String {
        tr(id: "Cek \(browser)", en: "Check \(browser)")
    }
    static func waitingInBrowser(_ browser: String) -> String {
        tr(id: "Menunggu Anda di \(browser)", en: "Waiting for you in \(browser)")
    }
    static func waitingClickIcon(_ browser: String) -> String {
        tr(id: "Klik ikon ini di toolbar \(browser). Rekaman langsung mulai.",
           en: "Click this icon in \(browser)'s toolbar. Recording starts right away.")
    }
    static var guideClickHere: String { tr(id: "Klik ikon ini", en: "Click this icon") }
    static var guideClickHereDetail: String {
        tr(id: "Rekaman tab ini langsung mulai.", en: "Recording this tab starts right away.")
    }
    static var guideOrPress: String { tr(id: "atau tekan", en: "or press") }
    static func guidePress(_ shortcut: String) -> String { tr(id: "Tekan \(shortcut)", en: "Press \(shortcut)") }
    static var guideOpenPuzzle: String { tr(id: "Klik ikon puzzle", en: "Click the puzzle icon") }
    static var guidePuzzleDetail: String {
        tr(id: "Ikon Memoir belum terlihat di toolbar. Puzzle-nya ada di bagian yang disorot.",
           en: "The Memoir icon isn't visible in the toolbar. The puzzle is in the highlighted area.")
    }
    static var guidePickMemoir: String { tr(id: "Pilih Memoir Bridge", en: "Choose Memoir Bridge") }
    static var guidePickMemoirDetail: String {
        tr(id: "Rekaman langsung mulai. Klik pin di sebelahnya supaya lain kali ikonnya langsung terlihat.",
           en: "Recording starts right away. Click the pin next to it to keep the icon visible next time.")
    }
    static var guideToolbarHidden: String { tr(id: "Toolbar sedang tersembunyi", en: "The toolbar is hidden") }
    static var guideToolbarHiddenDetail: String {
        tr(id: "Dekatkan kursor ke tepi atas layar untuk memunculkan toolbar, lalu klik ikon Memoir.",
           en: "Move the pointer to the top edge of the screen to reveal the toolbar, then click the Memoir icon.")
    }
    static var guideClickPink: String { tr(id: "Klik ikon merah muda", en: "Click the pink icon") }
    static var guideClickPinkDetail: String {
        tr(id: "Itu ikon Memoir di toolbar. Tidak terlihat? Buka ikon puzzle, lalu pilih Memoir Bridge.",
           en: "That's Memoir in the toolbar. Can't see it? Open the puzzle icon, then choose Memoir Bridge.")
    }
    static var guideOrClickPink: String {
        tr(id: "Atau klik ikon merah muda di toolbar. Tidak terlihat? Buka ikon puzzle, lalu pilih Memoir Bridge.",
           en: "Or click the pink icon in the toolbar. Can't see it? Open the puzzle icon, then choose Memoir Bridge.")
    }

    static var mutedSpeechCollapsed: String { tr(id: "Mic mute", en: "Mic muted") }
    static var mutedSpeechBanner: String {
        tr(id: "Anda sedang bicara, tapi mic masih mute",
           en: "You're speaking, but your mic is muted")
    }
    static var mute: String { "Mute" }
    static var unmute: String { "Unmute" }
    static var muteMicA11y: String { tr(id: "Mute mikrofon", en: "Mute microphone") }
    static var unmuteMicA11y: String { tr(id: "Unmute mikrofon", en: "Unmute microphone") }
    static var micMutedHelp: String {
        tr(id: "Mic mati — klik untuk menyalakan", en: "Mic muted — click to unmute")
    }
    static var micLiveHelp: String {
        tr(id: "Mic nyala — klik untuk mematikan", en: "Mic active — click to mute")
    }

    static var markMomentA11y: String { tr(id: "Tandai momen", en: "Mark moment") }
    static var markMomentHelp: String {
        tr(id: "Tandai momen penting (⌘⇧M)", en: "Mark key moment (⌘⇧M)")
    }
    static var topBarDoubleClickHelp: String {
        tr(id: "Klik dua kali di sini: tandai momen", en: "Double-click here to mark a moment")
    }
    static var focusSourceHelp: String {
        tr(id: "Klik untuk membuka sumber yang sedang direkam",
           en: "Click to switch to the recording source")
    }
    static var windowMinimizedWarning: String {
        tr(id: "Jendela sedang di-minimize/tersembunyi — tampilkan jendela agar video tidak hitam.",
           en: "Window appears minimized or hidden — show it onscreen so the video isn't black.")
    }

    // MARK: - Footer & Ping

    static var notchPanelA11y: String { tr(id: "Panel notch Memoir", en: "Memoir notch panel") }
    static var pinA11y: String { tr(id: "Tahan panel tetap terbuka", en: "Pin panel open") }
    static var unpinA11y: String { tr(id: "Lepas pin panel", en: "Unpin panel") }
    static var pinnedHelp: String {
        tr(id: "Panel ditahan terbuka — klik untuk melepas",
           en: "Panel pinned open — click to unpin")
    }
    static var settingsTitle: String { tr(id: "Pengaturan", en: "Settings") }
    static var recordingsTitle: String { tr(id: "Rekaman", en: "Recordings") }
    static var backTitle: String { tr(id: "Kembali", en: "Back") }
    static var mirrorTitle: String { tr(id: "Cermin", en: "Mirror") }
    static var mirrorHelp: String { tr(id: "Cermin: lihat diri Anda lewat kamera depan", en: "Mirror: check yourself with the front camera") }
    static var mirrorNoCamera: String { tr(id: "Kamera tidak ditemukan.", en: "No camera found.") }
    static var mirrorPermissionPrompt: String {
        tr(id: "Izinkan akses kamera untuk memakai Cermin.", en: "Allow camera access to use Mirror.")
    }
    static var mirrorPermissionDenied: String {
        tr(id: "Akses kamera belum diizinkan. Aktifkan Memoir di Pengaturan Sistem → Kamera.",
           en: "Camera access is off. Turn on Memoir in System Settings → Camera.")
    }
    static var annotateTitle: String { tr(id: "Corat-coret", en: "Annotate") }
    static var annotateHelp: String {
        tr(id: "Corat-coret layar (⌃⌥D)", en: "Annotate screen (⌃⌥D)")
    }
    static var annotatePointer: String { tr(id: "Kursor (klik tembus)", en: "Cursor (click through)") }
    static var annotatePen: String { tr(id: "Coret bebas", en: "Freehand") }
    static var annotateRect: String { tr(id: "Kotak", en: "Rectangle") }
    static var annotateArrow: String { tr(id: "Panah", en: "Arrow") }
    static var annotateUndo: String { tr(id: "Urungkan (⌘Z)", en: "Undo (⌘Z)") }
    static var annotateClear: String { tr(id: "Hapus semua coretan", en: "Clear all drawings") }
    static var annotateCollapse: String { tr(id: "Ciutkan toolbar", en: "Collapse toolbar") }
    static var annotateExpand: String { tr(id: "Lebarkan toolbar", en: "Expand toolbar") }
    static var annotateClose: String { tr(id: "Tutup corat-coret", en: "Close annotation") }
    static var annotateToolsHelp: String { tr(id: "Alat & warna", en: "Tools & colors") }
    static var annotateTabUnsupportedMessage: String {
        tr(id: "Halaman browser ini membatasi skrip corat-coret.",
           en: "This browser page restricts drawing scripts.")
    }
    static var dismissBannerA11y: String { tr(id: "Tutup pesan status", en: "Dismiss status message") }

    static var networkOffline: String { "Offline" }
    static var pingHelp: String { tr(id: "Ping ke 1.1.1.1", en: "Ping to 1.1.1.1") }

    // MARK: - Offline Mic & Meter

    static var microphonesTitle: String { tr(id: "Mikrofon", en: "Microphones") }
    static func selectedCount(_ count: Int) -> String {
        tr(id: "\(count) dipilih", en: "\(count) selected")
    }
    static var resetMicA11y: String {
        tr(id: "Reset mikrofon ke default", en: "Reset microphone to default")
    }
    static var resetMicHelp: String {
        tr(id: "Kembali ke mic default saja", en: "Reset to default microphone only")
    }
    static var noMicrophonesFound: String {
        tr(id: "Tidak ada mikrofon ditemukan.", en: "No microphones found.")
    }
    static var defaultBadge: String { "Default" }
    static var outputTitle: String { tr(id: "Hasil", en: "Output") }
    static var volumeTitle: String { "Volume" }
    static var volumeA11y: String {
        tr(id: "Volume input mikrofon", en: "Microphone input volume")
    }
    static var volumeHelpSupported: String {
        tr(id: "Atur volume input mikrofon (tersinkron dengan System Settings)",
           en: "Adjust microphone input volume (synced with System Settings)")
    }
    static var volumeHelpUnsupported: String {
        tr(id: "Perangkat ini tidak mendukung pengaturan volume input langsung",
           en: "This device doesn't support direct input volume control")
    }
    static var intensityTitle: String { tr(id: "Intensitas", en: "Input Level") }
    static func monitoringMic(_ name: String) -> String {
        tr(id: "Dipantau: \(name)", en: "Monitoring: \(name)")
    }
    static var meterLevelA11y: String {
        tr(id: "Intensitas volume mikrofon", en: "Microphone input level")
    }
    static var meterSilentLabel: String { tr(id: "Diam", en: "Quiet") }
    static var micTestPrompt: String {
        tr(id: "Uji level suara mikrofon", en: "Test microphone input level")
    }
    static var enableButton: String { tr(id: "Aktifkan", en: "Enable") }
    static var micPermissionInactive: String {
        tr(id: "Izin mic belum aktif", en: "Mic permission disabled")
    }
    static var openSettingsButton: String { tr(id: "Buka Pengaturan", en: "Open Settings") }

    // MARK: - Daftar Rekaman (Library)

    static var openFolderA11y: String { tr(id: "Buka folder rekaman", en: "Open recordings folder") }
    static var openFolderHelp: String { tr(id: "Buka folder penyimpanan rekaman", en: "Open recordings folder") }
    static var searchRecordingsPlaceholder: String { tr(id: "Cari rekaman", en: "Search recordings") }
    static var clearSearchRecordingsA11y: String {
        tr(id: "Hapus pencarian rekaman", en: "Clear recordings search")
    }
    static var noMatchingRecordings: String {
        tr(id: "Tidak ada rekaman yang cocok.", en: "No matching recordings.")
    }
    static var noRecordingsYet: String { tr(id: "Belum ada rekaman.", en: "No recordings yet.") }
    static func noFilteredRecordings(_ filter: LibraryFilter) -> String {
        switch filter {
        case .semua: return noRecordingsYet
        case .audio: return tr(id: "Belum ada rekaman audio.", en: "No audio recordings yet.")
        case .video: return tr(id: "Belum ada rekaman video.", en: "No video recordings yet.")
        }
    }
    static var play: String { tr(id: "Putar", en: "Play") }
    static var stop: String { tr(id: "Berhenti", en: "Stop") }
    static var stopPlaybackA11y: String { tr(id: "Berhenti memutar", en: "Stop playback") }
    static var openVideo: String { tr(id: "Buka video", en: "Open video") }
    static func openDetailsA11y(_ title: String) -> String {
        tr(id: "Buka detail \(title)", en: "Open details for \(title)")
    }
    static var openDetailsHelp: String {
        tr(id: "Buka: putar, lompat ke penanda, potong, transkrip",
           en: "Open: play, jump to markers, trim, transcript")
    }
    static var moveToTrashHelp: String { tr(id: "Pindahkan ke Trash", en: "Move to Trash") }
    static func deleteTitleA11y(_ title: String) -> String {
        tr(id: "Hapus \(title)", en: "Delete \(title)")
    }
    static var deleteMoveToTrashHelp: String {
        tr(id: "Hapus (pindahkan ke Trash)", en: "Delete (move to Trash)")
    }

    // MARK: - Transkrip

    static var transcriptUnsupported: String {
        tr(id: "Format ini belum bisa ditranskrip", en: "This format cannot be transcribed")
    }
    static var openTranscript: String { tr(id: "Buka transkrip", en: "Open transcript") }
    static var createTranscriptHint: String {
        tr(id: "Buat transkrip (bahasa Indonesia)", en: "Create transcript (Indonesian)")
    }
    static var transcriptQueuedHelp: String {
        tr(id: "Menunggu giliran transkrip — klik untuk batal",
           en: "Queued for transcription — click to cancel")
    }
    static func transcriptDownloadingHelp(_ percent: Int) -> String {
        tr(id: "Mengunduh model Whisper \(percent)% — klik untuk batal",
           en: "Downloading Whisper model \(percent)% — click to cancel")
    }
    static var transcriptPreparingHelp: String {
        tr(id: "Menyiapkan transkrip — klik untuk batal",
           en: "Preparing transcript — click to cancel")
    }
    static func transcriptRunningHelp(_ percent: Int) -> String {
        tr(id: "Mentranskrip \(percent)% — klik untuk batal",
           en: "Transcribing \(percent)% — click to cancel")
    }
    static func transcriptFailedHelp(_ reason: String) -> String {
        tr(id: "Transkrip gagal: \(reason) Klik untuk coba lagi.",
           en: "Transcription failed: \(reason) Click to retry.")
    }

    static func transcriptHeaderCount(_ count: Int?) -> String {
        guard let count else { return tr(id: "TRANSKRIP", en: "TRANSCRIPT") }
        if isIndonesian { return "TRANSKRIP · \(count) BARIS" }
        return count == 1 ? "TRANSCRIPT · 1 LINE" : "TRANSCRIPT · \(count) LINES"
    }
    static var copyTitle: String { tr(id: "Salin", en: "Copy") }
    static var saveTxtTitle: String { tr(id: "Simpan .txt", en: "Save .txt") }
    static var redoTitle: String { tr(id: "Ulangi", en: "Redo") }
    static var redoConfirmPrompt: String { tr(id: "Ulangi transkrip?", en: "Redo transcript?") }
    static var redoConfirmHelp: String {
        tr(id: "Mulai ulang transkrip dari awal (hasil lama diganti)",
           en: "Re-run transcription from scratch (replaces current result)")
    }
    static var searchTranscriptPlaceholder: String {
        tr(id: "Cari kata di transkrip", en: "Search transcript")
    }
    static var clearTranscriptSearchA11y: String {
        tr(id: "Hapus pencarian transkrip", en: "Clear transcript search")
    }
    static var noMatchingSegments: String {
        tr(id: "Tidak ada segmen yang cocok.", en: "No matching segments.")
    }
    static var transcriptQueuedTitle: String { tr(id: "Menunggu giliran", en: "In queue") }
    static func transcriptQueuedDetail(_ maxJobs: Int) -> String {
        tr(id: "Paling banyak \(maxJobs) transkrip berjalan bersamaan.",
           en: "Up to \(maxJobs) transcriptions run at the same time.")
    }
    static func transcriptDownloadingTitle(_ percent: Int) -> String {
        tr(id: "Mengunduh model Whisper… \(percent)%",
           en: "Downloading Whisper model… \(percent)%")
    }
    static var transcriptDownloadingDetail: String {
        tr(id: "Model large-v3-turbo diunduh sekali saja (±875 MB) lalu dipakai offline.",
           en: "The large-v3-turbo model downloads once (~875 MB) and runs offline.")
    }
    static var transcriptPreparingTitle: String { tr(id: "Menyiapkan…", en: "Preparing…") }
    static var transcriptPreparingDetail: String {
        tr(id: "Mengonversi suara dan memuat model Whisper large-v3-turbo.",
           en: "Converting audio and loading Whisper large-v3-turbo.")
    }
    static func transcriptRunningTitle(_ percent: Int) -> String {
        tr(id: "Mentranskrip… \(percent)%", en: "Transcribing… \(percent)%")
    }
    static var transcriptRunningDetail: String {
        tr(id: "Berjalan di latar belakang. Notch boleh ditutup.",
           en: "Running in the background. You can close the notch.")
    }
    static var transcriptFailedTitle: String { tr(id: "Transkrip gagal", en: "Transcription failed") }
    static var retryTitle: String { tr(id: "Coba lagi", en: "Retry") }
    static var noSpeechDetectedTitle: String {
        tr(id: "Tidak ada ucapan yang dikenali", en: "No speech detected")
    }
    static var noSpeechDetectedDetail: String {
        tr(id: "Suara terlalu pelan, terlalu jauh dari mic, atau bukan bahasa Indonesia.",
           en: "Speech was too quiet, too far from the mic, or not in Indonesian.")
    }
    static var noTranscriptTitle: String { tr(id: "Belum ada transkrip", en: "No transcript yet") }
    static var noTranscriptDetail: String {
        tr(id: "Ucapan diubah jadi teks bahasa Indonesia memakai Whisper large-v3-turbo di Mac ini.",
           en: "Transcribes Indonesian speech locally on this Mac using Whisper large-v3-turbo.")
    }
    static var createTranscriptButton: String { tr(id: "Buat transkrip", en: "Create transcript") }

    // MARK: - Detail Rekaman (Player, Marker, Trim)

    static var revealInFinder: String { tr(id: "Tampilkan di Finder", en: "Reveal in Finder") }
    static func unsupportedFormatMessage(_ ext: String) -> String {
        tr(id: "Format \(ext) tidak bisa diputar atau dipotong di Memoir.",
           en: "\(ext) files cannot be played or trimmed in Memoir.")
    }
    static var openInOtherApp: String { tr(id: "Buka di aplikasi lain", en: "Open in another app") }
    static func playbackAccessibility(_ playing: Bool) -> String {
        playing ? tr(id: "Jeda pemutaran", en: "Pause playback")
                : tr(id: "Putar rekaman", en: "Play recording")
    }
    static var skipBackwardA11y: String { tr(id: "Mundur 5 detik", en: "Back 5 seconds") }
    static var skipForwardA11y: String { tr(id: "Maju 5 detik", en: "Forward 5 seconds") }
    static func playbackSpeedA11y(_ rate: Float) -> String {
        let rateText = rate == 1.0 ? "1" : rate == 1.5 ? "1.5" : "2"
        return tr(id: "Kecepatan putar \(rateText) kali", en: "Playback speed \(rateText)x")
    }
    static var playbackSpeedHelp: String {
        tr(id: "Ubah kecepatan putar (1x / 1.5x / 2x)",
           en: "Change playback speed (1x / 1.5x / 2x)")
    }
    static var unmuteAudio: String { tr(id: "Bunyikan suara", en: "Unmute audio") }
    static var muteAudio: String { tr(id: "Bisukan suara", en: "Mute audio") }
    static var playerMutedHelp: String {
        tr(id: "Bisukan aktif — klik untuk menyalakan suara",
           en: "Muted — click to unmute")
    }
    static var playerMuteHelp: String { tr(id: "Matikan suara pemutar", en: "Mute player") }
    static func markersHeader(_ count: Int) -> String {
        tr(id: "PENANDA · \(count)", en: "MARKERS · \(count)")
    }
    static var noMarkersHint: String {
        tr(id: "Belum ada penanda. Saat merekam: klik dua kali bagian kosong panel, tombol bendera, atau ⌘⇧M.",
           en: "No markers yet. While recording: double-click any empty part of the panel, click the flag button, or press ⌘⇧M.")
    }
    static var trimHeader: String { tr(id: "POTONG", en: "TRIM") }
    static var trimStartLabel: String { tr(id: "Awal", en: "Start") }
    static var trimEndLabel: String { tr(id: "Akhir", en: "End") }
    static func newDuration(_ text: String) -> String {
        tr(id: "Durasi baru \(text)", en: "New duration \(text)")
    }
    static var saveTrimCopy: String { tr(id: "Simpan baru", en: "Save copy") }
    static var replaceOriginal: String { tr(id: "Ganti asli", en: "Replace original") }
    static var replaceOriginalHelp: String {
        tr(id: "File asli dipindah ke Trash", en: "Original file will be moved to Trash")
    }
    static var useCurrentPosition: String { tr(id: "Pakai posisi saat ini", en: "Use current position") }

    // MARK: - Pengaturan (Settings)

    static var settingsLanguageSection: String { tr(id: "Bahasa", en: "Language") }
    static var settingsLanguageTitle: String { tr(id: "Bahasa tampilan", en: "Display language") }
    static var settingsLanguageDetail: String {
        tr(id: "Berubah langsung tanpa perlu membuka ulang Memoir.",
           en: "Updates immediately without restarting Memoir.")
    }
    static var settingsRecordingSection: String { tr(id: "Rekaman", en: "Recording") }
    static var settingsIncludeNotch: String {
        tr(id: "Notch ikut terekam", en: "Include notch in recording")
    }
    static var settingsIncludeNotchDetail: String {
        tr(id: "Panel Memoir terlihat di video Layar penuh.",
           en: "Show the Memoir panel in full-display recordings.")
    }
    static var settingsCountdownTitle: String {
        tr(id: "Hitung mundur", en: "Countdown")
    }
    static var settingsCountdownDetail: String {
        tr(id: "Jeda sebelum rekaman dimulai saat tombol rekam ditekan.",
           en: "Delay before recording starts when you press record.")
    }
    static func countdownSeconds(_ seconds: Int) -> String {
        tr(id: "\(seconds) dtk", en: "\(seconds)s")
    }
    static var settingsTranscriptSection: String { tr(id: "Transkrip", en: "Transcript") }
    static var settingsTranscriptModeTitle: String { tr(id: "Mode transkrip", en: "Transcription mode") }
    static var settingsTranscriptAccurateDetail: String {
        tr(id: "Hasil paling rapi, prosesnya lebih lama. Berlaku untuk transkrip berikutnya.",
           en: "Cleanest result, takes longer. Applies to the next transcript.")
    }
    static var settingsTranscriptFastDetail: String {
        tr(id: "Sekitar 2× lebih cepat, akurasi sedikit turun. Berlaku untuk transkrip berikutnya.",
           en: "About 2× faster, slightly less accurate. Applies to the next transcript.")
    }
    static var transcriptModeAccurate: String { tr(id: "Akurat", en: "Accurate") }
    static var transcriptModeFast: String { tr(id: "Cepat", en: "Fast") }
    static var systemDefaultMic: String { tr(id: "Default sistem", en: "System default") }
    static var onlineMicPickerHelp: String {
        tr(id: "Pilih mikrofon untuk rekaman Online", en: "Choose the microphone for Online recordings")
    }
    static var settingsMicGainTitle: String { tr(id: "Volume mic di hasil", en: "Mic level in result") }
    static var settingsMicGainDetail: String {
        tr(id: "Naikkan bila suaramu terlalu pelan dibanding suara meeting, turunkan bila terlalu keras. Rekaman Online berikutnya.",
           en: "Raise it if your voice is too quiet next to the meeting audio, lower it if too loud. Applies to the next Online recording.")
    }
    static var settingsKeepMicStem: String { tr(id: "Simpan mic sebagai file terpisah", en: "Also save mic as a separate file") }
    static var settingsKeepMicStemDetail: String {
        tr(id: "Rekaman Online juga menghasilkan file (mic).m4a berisi suaramu saja, tanpa penguatan.",
           en: "Online recordings also produce a (mic).m4a file with only your voice, without gain.")
    }
    static var settingsVocabTitle: String { tr(id: "Nama & istilah khusus", en: "Custom names & terms") }
    static var settingsVocabDetail: String {
        tr(id: "Nama orang atau istilah yang sering disebut, pisahkan dengan koma. Membantu ejaan di transkrip berikutnya.",
           en: "Names or terms you often say, separated by commas. Improves spelling in the next transcript.")
    }
    static var settingsVocabPlaceholder: String { tr(id: "mis. Acme, Docker, Budi", en: "e.g. Acme, Docker, Budi") }
    static var saveTitle: String { tr(id: "Simpan", en: "Save") }
    static func recoveredRecordingsMessage(_ count: Int) -> String {
        tr(id: "\(count) rekaman yang terputus dipulihkan ke folder rekaman.",
           en: "\(count) interrupted recording(s) recovered into the recordings folder.")
    }
    static func diskLowWarning(gigabytes: Double) -> String {
        let gb = String(format: "%.1f", gigabytes)
        return tr(id: "Ruang disk tersisa \(gb) GB. Rekaman akan dihentikan otomatis bila hampir penuh.",
                  en: "Only \(gb) GB of disk space left. Recording will stop automatically when it runs out.")
    }
    static var diskFullStoppedMessage: String {
        tr(id: "Rekaman dihentikan otomatis karena ruang disk hampir habis.",
           en: "Recording stopped automatically because disk space is almost full.")
    }
    static func diskTooLowToStartMessage(gigabytes: Double) -> String {
        let gb = String(format: "%.1f", gigabytes)
        return tr(id: "Ruang disk hanya \(gb) GB, terlalu sedikit untuk mulai merekam. Kosongkan ruang dulu.",
                  en: "Only \(gb) GB of disk space, too little to start recording. Free up some space first.")
    }
    static var processingFallbackNote: String {
        tr(id: "Penggabungan audio gagal, jadi file disimpan mentah (.mov). Lihat Console.app untuk detailnya.",
           en: "Audio merge failed, so the file was saved raw (.mov). See Console.app for details.")
    }
    static var settingsWhileRecordingSection: String {
        tr(id: "Saat merekam", en: "While Recording")
    }
    static var settingsMutedAlert: String {
        tr(id: "Peringatan mic ter-mute", en: "Muted mic alert")
    }
    static var settingsMutedAlertDetail: String {
        tr(id: "Notch berkedip bila Anda bicara lebih dari 1 detik saat mic mute.",
           en: "Flash the notch if you speak for over 1 second while muted.")
    }
    static var settingsMarkHint: String {
        tr(id: "Tandai momen penting: klik dua kali bagian kosong panel, tombol bendera, atau ⌘⇧M.",
           en: "Mark key moments: double-click any empty part of the panel, click the flag button, or press ⌘⇧M.")
    }
    static var settingsShortcutsSection: String {
        tr(id: "Shortcut global", en: "Global Shortcuts")
    }
    static var settingsEnableShortcuts: String {
        tr(id: "Aktifkan shortcut", en: "Enable shortcuts")
    }
    static var settingsEnableShortcutsDetail: String {
        tr(id: "Bekerja di aplikasi apa pun, tanpa membuka notch.",
           en: "Works in any app without opening the notch.")
    }
    static var shortcutInUseByOtherApp: String {
        tr(id: "dipakai aplikasi lain", en: "in use by another app")
    }
    static var hotkeyToggleRecord: String {
        tr(id: "Mulai / Stop rekam", en: "Start / Stop recording")
    }
    static var hotkeyTogglePause: String { tr(id: "Jeda / Lanjut", en: "Pause / Resume") }
    static var hotkeyToggleMute: String { tr(id: "Mute / Unmute mic", en: "Mute / Unmute mic") }
    static var hotkeyMark: String { tr(id: "Tandai momen", en: "Mark moment") }
    static var hotkeyToggleAnnotate: String { tr(id: "Corat-coret layar", en: "Screen annotation") }
    static var settingsAppSection: String { tr(id: "Aplikasi", en: "App") }
    static var settingsShowMenuBarIcon: String {
        tr(id: "Ikon di menu bar", en: "Menu bar icon")
    }
    static var settingsShowMenuBarIconDetail: String {
        tr(id: "Tampilkan ikon Memoir di menu bar macOS.", en: "Show the Memoir icon in the macOS menu bar.")
    }
    static var settingsRecordingsFolderTitle: String {
        tr(id: "Lokasi simpan rekaman", en: "Save recordings to")
    }
    static var settingsChooseFolderButton: String { tr(id: "Ubah…", en: "Change…") }
    static var settingsChooseFolderPrompt: String { tr(id: "Pilih Folder", en: "Choose Folder") }
    static var settingsResetFolderHelp: String {
        tr(id: "Kembalikan ke ~/Movies/Memoir", en: "Reset to ~/Movies/Memoir")
    }
    static var settingsQuitDetail: String {
        tr(id: "Menutup aplikasi Memoir sepenuhnya.", en: "Close Memoir completely.")
    }
    static var settingsQuitButton: String { tr(id: "Keluar", en: "Quit") }
    static func footerCredit(_ version: String) -> String {
        tr(id: "Memoir \(version) · dibuat oleh Abdul Aziz",
           en: "Memoir \(version) · created by Abdul Aziz")
    }

    // MARK: - Pesan Status & Error

    static var screenPermissionMessage: String {
        tr(id: "Izinkan Memoir di System Settings → Privacy & Security → Screen & System Audio Recording, lalu buka ulang Memoir.",
           en: "Allow Memoir in System Settings → Privacy & Security → Screen & System Audio Recording, then reopen Memoir.")
    }
    static var micPermissionSettingsMessage: String {
        tr(id: "Izinkan mikrofon di System Settings → Privacy & Security → Microphone.",
           en: "Allow microphone access in System Settings → Privacy & Security → Microphone.")
    }
    static var micPermissionVoiceMemoMessage: String {
        tr(id: "Izinkan mikrofon untuk Memoir di System Settings → Privacy & Security → Microphone.",
           en: "Allow microphone access for Memoir in System Settings → Privacy & Security → Microphone.")
    }
    static var recordingInterruptedMessage: String {
        tr(id: "Rekaman berhenti: jendela ditutup atau izin dicabut.",
           en: "Recording stopped: the window was closed or permission was revoked.")
    }
    static var selectSourceFirstMessage: String {
        tr(id: "Pilih dulu layar, aplikasi, jendela, atau tab yang mau direkam.",
           en: "Select a display, app, window, or tab to record first.")
    }
    static var sourceNotFoundMessage: String {
        tr(id: "Sumber tidak ditemukan lagi. Tekan ↻ lalu pilih ulang.",
           en: "Source is no longer available. Press ↻ and select again.")
    }
    static var onlineMicDeniedMessage: String {
        tr(id: "Mic tidak diizinkan — merekam tanpa suara Anda.",
           en: "Mic not allowed — recording without your voice.")
    }
    static var selectAtLeastOneMicMessage: String {
        tr(id: "Pilih minimal satu mikrofon.", en: "Select at least one microphone.")
    }
    static func startRecordingFailed(_ detail: String, isVoiceMemo: Bool) -> String {
        if isVoiceMemo {
            return tr(id: "Gagal mulai merekam: \(detail)",
                      en: "Failed to start recording: \(detail)")
        }
        return tr(id: "Gagal mulai merekam. Pastikan izin Screen & System Audio Recording aktif. (\(detail))",
                  en: "Failed to start recording. Make sure Screen & System Audio Recording permission is enabled. (\(detail))")
    }
    static var emptyRecordingMessage: String {
        tr(id: "Rekaman kosong: tidak ada gambar/suara yang diterima, jadi tidak ada file yang disimpan.",
           en: "Empty recording: no video or audio was received, so no file was saved.")
    }
    static func savedSingleMessage(_ fileName: String) -> String {
        tr(id: "Tersimpan: \(fileName)", en: "Saved: \(fileName)")
    }
    static func savedMultipleMessage(count: Int, list: String) -> String {
        tr(id: "Tersimpan \(count) file: \(list)", en: "Saved \(count) files: \(list)")
    }

    // Tab Session
    static var browserNotConnectedMessage: String {
        tr(id: "Browser belum tersambung ke Memoir. Pastikan ekstensi Memoir aktif, lalu coba lagi.",
           en: "Browser isn't connected to Memoir yet. Make sure the Memoir extension is active, then try again.")
    }
    static var tabCancelledMessage: String {
        tr(id: "Rekam tab dibatalkan.", en: "Tab recording cancelled.")
    }
    static var tabFailedFallbackMessage: String {
        tr(id: "Gagal merekam tab.", en: "Failed to record tab.")
    }
    static var tabMicMissingMessage: String {
        tr(id: "Mic tidak ditemukan — merekam tab tanpa suara Anda.",
           en: "Microphone not found — recording tab without your voice.")
    }
    static var tabMicFailedMessage: String {
        tr(id: "Mic gagal dipakai — merekam tab tanpa suara Anda.",
           en: "Microphone failed — recording tab without your voice.")
    }
    static var browserUnresponsiveOnSave: String {
        tr(id: "Browser tidak merespons saat menyimpan.",
           en: "Browser did not respond while saving.")
    }

    // Bridge
    static var bridgeReadyMessage: String {
        tr(id: "Memoir sudah siap. Sekarang klik ikon Memoir di toolbar browser, lalu Hubungkan.",
           en: "Memoir is ready. Now click the Memoir icon in your browser toolbar, then Connect.")
    }
    static var bridgeSocketFailedMessage: String {
        tr(id: "Gagal membuka sambungan di ~/Library/Application Support/Memoir. Coba buka ulang Memoir.",
           en: "Failed to open socket in ~/Library/Application Support/Memoir. Try reopening Memoir.")
    }
    static func bridgeRegisteredLine(_ list: [String]) -> String {
        list.isEmpty
            ? tr(id: "Terdaftar di: belum ada browser", en: "Registered in: no browsers yet")
            : tr(id: "Terdaftar di: ", en: "Registered in: ") + list.joined(separator: ", ")
    }
    static func bridgeListeningLine(_ listening: Bool) -> String {
        listening
            ? tr(id: "Sambungan Memoir: siap", en: "Memoir bridge: ready")
            : tr(id: "Sambungan Memoir: gagal dibuka", en: "Memoir bridge: failed to open")
    }
    static func bridgeConnectedLine(_ summaries: [(bundleID: String, tabs: Int)]) -> String {
        if summaries.isEmpty {
            return tr(id: "Browser tersambung: belum ada", en: "Connected browsers: none")
        }
        let formatted = summaries.map { item in
            let count = isIndonesian ? "\(item.tabs) tab" : (item.tabs == 1 ? "1 tab" : "\(item.tabs) tabs")
            return "\(item.bundleID) · \(count)"
        }.joined(separator: ", ")
        return tr(id: "Browser tersambung: ", en: "Connected browsers: ") + formatted
    }
    static var bridgeDisconnectedError: String {
        tr(id: "Sambungan ke browser terputus.", en: "Connection to browser was lost.")
    }
    static var bridgeUnresponsiveAbort: String {
        tr(id: "Browser tidak merespons; rekaman disimpan sampai potongan terakhir yang diterima.",
           en: "Browser did not respond; recording was saved up to the last received chunk.")
    }
    static var unknownBrowserFallback: String {
        tr(id: "Browser", en: "Browser")
    }

    // Library / Transcript / Trim Messages
    static func trashedMessage(_ name: String) -> String {
        tr(id: "Dipindah ke Trash: \(name)", en: "Moved to Trash: \(name)")
    }
    static func deleteFailedMessage(_ name: String, error: String) -> String {
        tr(id: "Gagal menghapus \(name): \(error)", en: "Failed to delete \(name): \(error)")
    }
    static var trimCopySuffix: String { tr(id: "potong", en: "trimmed") }
    static func trimReplacedMessage(_ name: String) -> String {
        tr(id: "Dipotong: \(name) (aslinya di Trash)",
           en: "Trimmed: \(name) (original moved to Trash)")
    }
    static func trimFailedMessage(_ error: String) -> String {
        tr(id: "Gagal memotong: \(error)", en: "Failed to trim: \(error)")
    }
    static func transcriptUnsupportedMessage(_ ext: String) -> String {
        tr(id: "Format \(ext) belum bisa ditranskrip.",
           en: "\(ext) format cannot be transcribed yet.")
    }
    static func transcriptEmptyResultMessage(_ name: String) -> String {
        tr(id: "Transkrip kosong: tidak ada ucapan yang dikenali di \(name).",
           en: "Empty transcript: no speech detected in \(name).")
    }
    static func transcriptDoneMessage(_ name: String) -> String {
        tr(id: "Transkrip selesai: \(name)", en: "Transcript complete: \(name)")
    }
    static func transcriptFailedMessage(_ name: String) -> String {
        tr(id: "Transkrip gagal: \(name)", en: "Transcription failed: \(name)")
    }
    static var transcriptFailedGeneric: String {
        tr(id: "Transkrip gagal.", en: "Transcription failed.")
    }
    static var transcriptCopiedMessage: String {
        tr(id: "Transkrip disalin.", en: "Transcript copied.")
    }
    static func transcriptSaveFailedMessage(_ error: String) -> String {
        tr(id: "Gagal menyimpan transkrip: \(error)", en: "Failed to save transcript: \(error)")
    }

    // CaptureEngine Errors
    static var noMicrophoneError: String {
        tr(id: "Mikrofon tidak ditemukan.", en: "Microphone not found.")
    }
    static func writerFailedError(_ detail: String) -> String {
        tr(id: "Gagal menyiapkan file rekaman: \(detail)",
           en: "Failed to prepare recording file: \(detail)")
    }

    // Whisper Errors
    static var whisperNoAudioTrack: String {
        tr(id: "Rekaman ini tidak punya track suara.",
           en: "This recording has no audio track.")
    }
    static func whisperUnreadable(_ detail: String) -> String {
        tr(id: "Suara rekaman tidak bisa dibaca (\(detail)).",
           en: "Recording audio could not be read (\(detail)).")
    }
    static var whisperInsufficientDisk: String {
        tr(id: "Ruang penyimpanan tidak cukup untuk mengunduh model Whisper (±600 MB).",
           en: "Not enough storage space to download the Whisper model (~600 MB).")
    }
    static func whisperDownloadFailed(_ detail: String) -> String {
        tr(id: "Gagal mengunduh model Whisper (\(detail)).",
           en: "Failed to download Whisper model (\(detail)).")
    }
    static var whisperCorruptModel: String {
        tr(id: "File model Whisper rusak atau tidak cocok checksum-nya. Coba ulangi.",
           en: "Whisper model file is corrupted or failed checksum verification. Please try again.")
    }
    static var whisperInitFailed: String {
        tr(id: "Gagal memuat mesin Whisper large-v3-turbo.",
           en: "Failed to initialize Whisper large-v3-turbo engine.")
    }
    static var whisperUnsupportedAudioFormat: String {
        tr(id: "format suara tidak didukung", en: "unsupported audio format")
    }
    static var whisperBufferCopyFailed: String {
        tr(id: "gagal menyalin buffer audio", en: "failed to copy audio buffer")
    }
    static var whisperReaderStopped: String {
        tr(id: "pembacaan terhenti", en: "reading stopped unexpectedly")
    }
    static func whisperRuntimeCode(_ rc: Int32) -> String {
        tr(id: "kode whisper \(rc)", en: "whisper code \(rc)")
    }

    // MARK: - Setup Wizard

    static var settingsSetupTitle: String { tr(id: "Panduan pengaturan", en: "Setup wizard") }
    static var settingsSetupDetail: String {
        tr(id: "Atur ulang izin macOS atau pasang folder ekstensi Chrome.",
           en: "Review macOS permissions or install the Chrome extension folder.")
    }
    static var settingsSetupButton: String { tr(id: "Buka", en: "Open") }

    static var setupWindowTitle: String { tr(id: "Pengaturan Awal Memoir", en: "Memoir Setup") }
    static func setupStepBadge(_ current: Int, _ total: Int) -> String {
        tr(id: "Langkah \(current) dari \(total)", en: "Step \(current) of \(total)")
    }
    static var setupBack: String { tr(id: "Kembali", en: "Back") }
    static var setupNext: String { tr(id: "Lanjut", en: "Next") }
    static var setupSkip: String { tr(id: "Lewati", en: "Skip") }
    static var setupDone: String { tr(id: "Mulai Pakai Memoir", en: "Start Using Memoir") }

    static var setupPermTitle: String { tr(id: "Izin Sistem macOS", en: "macOS Permissions") }
    static var setupPermSubtitle: String {
        tr(id: "Berikan izin agar Memoir dapat merekam layar, audio sistem, dan mikrofon.",
           en: "Allow Memoir to record your screen, system audio, and microphone.")
    }
    static var setupPermScreenTitle: String { tr(id: "Rekam Layar & Audio Sistem", en: "Screen & System Audio") }
    static var setupPermScreenDesc: String {
        tr(id: "Wajib untuk merekam layar, jendela, dan suara meeting.",
           en: "Required to capture displays, windows, and meeting audio.")
    }
    static var setupPermMicTitle: String { tr(id: "Mikrofon", en: "Microphone") }
    static var setupPermMicDesc: String {
        tr(id: "Untuk merekam suara Anda saat meeting atau voice memo.",
           en: "To record your voice during meetings or voice memos.")
    }
    static var setupPermCameraTitle: String { tr(id: "Kamera (Opsional)", en: "Camera (Optional)") }
    static var setupPermCameraDesc: String {
        tr(id: "Hanya dipakai fitur Cermin untuk cek kamera sebelum meeting.",
           en: "Used only for the Mirror preview before joining a meeting.")
    }
    static var setupPermGranted: String { tr(id: "Diizinkan", en: "Allowed") }
    static var setupPermAllow: String { tr(id: "Izinkan", en: "Allow") }
    static var setupPermOpenSettings: String { tr(id: "Settings", en: "Settings") }
    static var setupPermRestartHint: String {
        tr(id: "Jika izin Rekam Layar baru diaktifkan di System Settings, buka ulang Memoir agar terdeteksi.",
           en: "If you just enabled Screen Recording in System Settings, reopen Memoir for it to take effect.")
    }

    static var setupFolderTitle: String { tr(id: "Pasang Folder Ekstensi Chrome", en: "Install Chrome Extension Folder") }
    static var setupFolderSubtitle: String {
        tr(id: "Diperlukan hanya jika Anda ingin merekam 1 tab Chrome secara terpisah meski pindah tab.",
           en: "Only needed if you want to record a single Chrome tab even when switching tabs.")
    }
    static var setupFolderLocationLabel: String { tr(id: "Lokasi folder ekstensi", en: "Extension folder location") }
    static var setupFolderChange: String { tr(id: "Ganti Folder…", en: "Change Folder…") }
    static var setupFolderPickerPrompt: String { tr(id: "Pilih Lokasi Folder", en: "Choose Location") }
    static var setupFolderInstallNext: String { tr(id: "Salin Folder & Lanjut", en: "Copy Folder & Next") }
    static var setupFolderSkip: String { tr(id: "Lewati (Tanpa Rekam Tab)", en: "Skip (No Tab Capture)") }
    static var setupFolderSkipNote: String {
        tr(id: "Jika dilewati, rekam Layar Penuh, Aplikasi, Jendela, Audio Mac, Voice Memo, dan Cermin tetap bisa dipakai.",
           en: "If skipped, Full Screen, App, Window, Mac Audio, Voice Memo, and Mirror still work normally.")
    }
    static var setupFolderMissingSource: String {
        tr(id: "Folder ChromeExtension tidak ditemukan di dalam bundle aplikasi.",
           en: "ChromeExtension folder was not found inside the app bundle.")
    }
    static func setupFolderCopyFailed(_ detail: String) -> String {
        tr(id: "Gagal menyalin folder: \(detail)", en: "Failed to copy folder: \(detail)")
    }

    static var setupLoadTitle: String { tr(id: "Muat Ekstensi di Chrome", en: "Load Extension in Chrome") }
    static var setupLoadSubtitle: String {
        tr(id: "Folder ekstensi sudah disalin. Tinggal muat sekali di halaman ekstensi Chrome:",
           en: "Extension folder copied. Load it once on Chrome's extensions page:")
    }
    static var setupLoadStep1: String {
        tr(id: "Buka halaman ekstensi Chrome lalu nyalakan Developer mode (pojok kanan atas).",
           en: "Open Chrome's extensions page and turn on Developer mode (top right).")
    }
    static var setupLoadStep2: String {
        tr(id: "Klik Load unpacked (pojok kiri atas), lalu pilih folder ChromeExtension tadi.",
           en: "Click Load unpacked (top left), then select the ChromeExtension folder.")
    }
    static var setupLoadStep3: String {
        tr(id: "Klik ikon puzzle di toolbar Chrome dan Pin Memoir Bridge agar mudah diakses.",
           en: "Click the puzzle icon in Chrome's toolbar and Pin Memoir Bridge.")
    }
    static var setupCopyOpenChrome: String {
        tr(id: "Salin chrome://extensions & Buka Browser", en: "Copy chrome://extensions & Open Browser")
    }
    static var setupCopiedChromeURL: String {
        tr(id: "Disalin! Tekan Cmd+V di address bar", en: "Copied! Press Cmd+V in address bar")
    }
    static var setupCopyPath: String { tr(id: "Salin Path", en: "Copy Path") }
    static var setupCopiedPath: String { tr(id: "Path Disalin", en: "Path Copied") }
    static var setupShowInFinder: String { tr(id: "Buka di Finder", en: "Show in Finder") }
    static var setupRecheckBridge: String { tr(id: "Cek Ulang", en: "Recheck") }
    static var setupBridgeWaiting: String {
        tr(id: "Menunggu sambungan dari ekstensi browser…", en: "Waiting for browser extension connection…")
    }
    static func setupBridgeConnected(_ browsers: String) -> String {
        tr(id: "Terhubung ke \(browsers)! Rekam 1 tab siap dipakai.",
           en: "Connected to \(browsers)! Single-tab capture is ready.")
    }
    static var setupLoadSkipNote: String {
        tr(id: "Bisa diselesaikan nanti; fitur rekam 1 tab belum aktif sebelum ekstensi dimuat.",
           en: "You can finish this later; single-tab capture stays inactive until loaded.")
    }
}
