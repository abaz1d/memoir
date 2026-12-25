import Foundation

// Teks untuk dock, berbagi rekaman, dan cara membuka notch.
extension L10n {
    static var hotkeyToggleNotch: String { tr(id: "Buka / Tutup notch", en: "Open / Close notch") }
    static var airDropHelp: String { tr(id: "Kirim lewat AirDrop", en: "Send via AirDrop") }
    static var airDropUnavailable: String {
        tr(id: "AirDrop tidak tersedia. Nyalakan Wi-Fi dan Bluetooth.",
           en: "AirDrop is not available. Turn on Wi-Fi and Bluetooth.")
    }
    static var openDetailsDragHelp: String {
        tr(id: "Klik untuk membuka, seret untuk memindahkan ke aplikasi lain",
           en: "Click to open, drag into another app")
    }
    static var settingsOpenOnClick: String { tr(id: "Buka notch dengan klik", en: "Click to open the notch") }
    static var settingsOpenOnClickDetail: String {
        tr(id: "Bila mati, notch terbuka saat kursor diarahkan ke sana.",
           en: "When off, the notch opens as soon as you hover over it.")
    }
    static var settingsPanelGlow: String { tr(id: "Cahaya tepi panel", en: "Panel edge glow") }
    static var settingsPanelGlowDetail: String {
        tr(id: "Cahaya warna-warni di sekeliling panel saat terbuka.", en: "Colorful glow around the open panel.")
    }
    static var settingsLaunchAtLogin: String { tr(id: "Buka saat login", en: "Open at login") }
    static var settingsLaunchAtLoginDetail: String {
        tr(id: "Memoir otomatis berjalan saat Mac dinyalakan.", en: "Start Memoir automatically with your Mac.")
    }
    static func launchAtLoginFailed(_ reason: String) -> String {
        tr(id: "Gagal mengubah buka saat login: \(reason)", en: "Failed to change open at login: \(reason)")
    }

    // MARK: Beranda

    static var homeTitle: String { tr(id: "Beranda", en: "Home") }
    static var homeRecord: String { tr(id: "Rekam", en: "Record") }
    static var homePickSource: String { tr(id: "Pilih sumber", en: "Pick a source") }
    static var homePickSourceHint: String { tr(id: "Layar, aplikasi, atau tab", en: "Display, app, or tab") }
    static var homeKindApp: String { tr(id: "Aplikasi", en: "App") }
    static var homeKindTab: String { tr(id: "Tab browser", en: "Browser tab") }
    static var homeOfflineTitle: String { tr(id: "Tatap muka", en: "In person") }
    static var homeRecordOffline: String { tr(id: "Rekam tatap muka dari mikrofon", en: "Record in person from the microphone") }
    static var homeChooseMics: String { tr(id: "Pilih mikrofon", en: "Choose microphones") }
    static var homeOpenLatest: String { tr(id: "Buka rekaman terakhir", en: "Open latest recording") }
    static var homeAllRecordings: String { tr(id: "Semua rekaman", en: "All recordings") }
    static func homeRecordingCount(_ count: Int) -> String {
        tr(id: "\(count) berkas", en: count == 1 ? "1 file" : "\(count) files")
    }
    static func homeTranscribing(_ percent: Int) -> String {
        tr(id: "Mentranskrip \(percent)%", en: "Transcribing \(percent)%")
    }

    // MARK: Panel saat merekam

    static var closePanel: String { tr(id: "Tutup panel", en: "Close panel") }
    static var moreTools: String { tr(id: "Menu lain", en: "More") }
    static var closeMore: String { tr(id: "Tutup menu lain", en: "Close more") }
    static var previewEnlarge: String { tr(id: "Perbesar pratinjau", en: "Enlarge preview") }
    static var previewShrink: String { tr(id: "Kecilkan pratinjau", en: "Shrink preview") }
    static var pausedLabel: String { tr(id: "Dijeda", en: "Paused") }
    static var bubbleShort: String { tr(id: "Kamera", en: "Camera") }
    static func recordingMicCount(_ count: Int) -> String {
        tr(id: "\(count) mikrofon", en: count == 1 ? "1 microphone" : "\(count) microphones")
    }

    // MARK: Kamera, detail, pengaturan

    static var cameraTitle: String { tr(id: "Kamera", en: "Camera") }
    static var bubbleOffHint: String { tr(id: "Wajah Anda melayang di layar", en: "Your face floats on screen") }
    static var bubbleOnHint: String { tr(id: "Sedang tampil di layar", en: "Showing on screen") }
    static var trimTitle: String { tr(id: "Potong", en: "Trim") }
    static var shareTitle: String { tr(id: "Bagikan", en: "Share") }
    static var copyTextTitle: String { tr(id: "Salin teks", en: "Copy text") }
    static var saveTextTitle: String { tr(id: "Simpan teks", en: "Save text") }
    static var playbackPositionA11y: String { tr(id: "Posisi putar", en: "Playback position") }
    static var settingsGeneral: String { tr(id: "Umum", en: "General") }
    static var settingsResolutionDetail: String {
        tr(id: "Untuk rekaman Online dengan video. Asli mengikuti ukuran sumbernya.",
           en: "For Online recordings with video. Native follows the source size.")
    }
    static var menuSettings: String { tr(id: "Pengaturan…", en: "Settings…") }

    // MARK: Alat gambar

    static var colorRed: String { tr(id: "Merah", en: "Red") }
    static var colorBlue: String { tr(id: "Biru", en: "Blue") }
    static var colorGreen: String { tr(id: "Hijau", en: "Green") }
    static var colorYellow: String { tr(id: "Kuning", en: "Yellow") }

    // MARK: Konfirmasi keluar

    /// Bergantian tiap kali ditanya, supaya leluconnya tidak basi.
    static var quitLines: [(title: String, detail: String)] {
        isIndonesian ? [
            ("Yah, notch-nya ditinggal sendirian?", "Nanti dia balik jadi lubang kamera biasa."),
            ("Yakin? Aku baru mau nyimak.", "Rapat berikutnya terpaksa pakai ingatan sendiri."),
            ("Udahan nih kita?", "Aku nggak nangis, ini cuma piksel."),
            ("Mau pulang duluan?", "Tenang, rahasia rapatmu aman denganku."),
        ] : [
            ("Leaving the notch all alone?", "It goes back to being a plain camera hole."),
            ("Sure? I was just about to listen.", "You'll have to remember the next meeting yourself."),
            ("So this is goodbye?", "I'm not crying, it's just a pixel."),
            ("Heading out early?", "Don't worry, your meeting secrets are safe with me."),
        ]
    }
    static var quitStay: String { tr(id: "Nggak jadi", en: "Never mind") }
    static var quitLeave: String { tr(id: "Iya, keluar", en: "Yes, quit") }
    static var quitGoodbye: String { tr(id: "Dadah…", en: "Bye-bye…") }
    static var quitSaving: String { tr(id: "Menyimpan rekaman dulu, sebentar ya.", en: "Saving your recording first, one moment.") }
    static var quitRecordingNote: String {
        tr(id: "Rekaman masih berjalan. Akan dihentikan dan disimpan dulu.",
           en: "You're still recording. It will be stopped and saved first.")
    }
    static var quitTranscriptNote: String {
        tr(id: "Transkrip yang belum selesai akan terhenti.", en: "Unfinished transcripts will stop.")
    }

    // MARK: Tooltip

    static var tipHome: String { tr(id: "Mulai rekam dan buka rekaman terakhir", en: "Start recording, open the latest one") }
    static var tipOnline: String { tr(id: "Rekam layar, aplikasi, atau tab browser", en: "Record a display, app, or browser tab") }
    static var tipOffline: String { tr(id: "Rekam tatap muka dari mikrofon", en: "Record in person from the microphone") }
    static var tipLibrary: String { tr(id: "Semua rekaman dan transkripnya", en: "All recordings and transcripts") }
    static var tipCamera: String { tr(id: "Cek penampilan dan atur bubble kamera", en: "Check yourself and set up the camera bubble") }
    static var showRecordedScreen: String {
        tr(id: "Lihat layar yang direkam\nNotch ditutup, rekaman tetap berjalan",
           en: "See the recorded screen\nCloses the notch, recording keeps going")
    }
    static var showRecordedSource: String {
        tr(id: "Buka yang sedang direkam", en: "Go to what's being recorded")
    }
    static var bubbleTip: String {
        tr(id: "Klik untuk ganti bentuk\nTarik tepinya untuk ubah ukuran, geser untuk pindah",
           en: "Click to change shape\nDrag the edge to resize, drag to move")
    }

    // MARK: Pesan status

    static let authorName = "Abdul Aziz"
    static func noticeSaved(_ count: Int) -> String {
        count == 1 ? tr(id: "Rekaman tersimpan", en: "Recording saved")
            : tr(id: "\(count) rekaman tersimpan", en: "\(count) recordings saved")
    }
    static var noticeOpen: String { tr(id: "Buka", en: "Open") }
}

// Halaman Browser di Pengaturan.
extension L10n {
    static var browserIntro: String {
        tr(id: "Ekstensi Memoir hanya dibutuhkan untuk merekam satu tab. Mode lain berjalan tanpa ekstensi.",
           en: "The Memoir extension is only needed to record a single tab. Other modes work without it.")
    }
    static var browserConnected: String { tr(id: "Terhubung", en: "Connected") }
    static var browserOutdated: String { tr(id: "Perlu diperbarui", en: "Update needed") }
    static var browserNotConnected: String { tr(id: "Belum terhubung", en: "Not connected") }
    static var browserClosed: String { tr(id: "Tertutup", en: "Closed") }
    static func browserConnectedDetail(tabs: Int, profiles: Int) -> String {
        let count = tr(id: "\(tabs) tab terbuka", en: tabs == 1 ? "1 open tab" : "\(tabs) open tabs")
        return profiles > 1 ? count + tr(id: " di \(profiles) profil", en: " in \(profiles) profiles") : count
    }
    static func browserOutdatedDetail(installed: String, latest: String) -> String {
        tr(id: "Ekstensinya versi \(installed), yang terbaru \(latest). Salin ulang lewat Pasang ekstensi, lalu muat ulang di halaman ekstensi browser.",
           en: "The extension is version \(installed); the latest is \(latest). Copy it again with Install extension, then reload it on the browser's extensions page.")
    }
    static var browserNotConnectedDetail: String {
        tr(id: "Ekstensi belum terpasang, dimatikan, atau masih menyambung (sampai 30 detik).",
           en: "The extension isn't installed, is turned off, or is still connecting (up to 30 seconds).")
    }
    static var browserClosedDetail: String {
        tr(id: "Buka browsernya untuk melihat status ekstensi.", en: "Open the browser to see the extension status.")
    }
    static var browserNoneInstalled: String {
        tr(id: "Tidak ada browser yang didukung di Mac ini. Rekam tab butuh Chrome, Edge, Brave, Arc, Vivaldi, atau Chromium.",
           en: "No supported browser on this Mac. Tab recording needs Chrome, Edge, Brave, Arc, Vivaldi, or Chromium.")
    }
    static var browserInstallTitle: String { tr(id: "Pasang ekstensi", en: "Install extension") }
    static var browserInstallDetail: String {
        tr(id: "Panduan langkah demi langkah. Ulangi di setiap browser atau profil yang mau dipakai.",
           en: "A step-by-step guide. Repeat it for every browser or profile you want to use.")
    }
}
