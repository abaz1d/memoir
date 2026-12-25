import AppKit
import Foundation
import ScreenCaptureKit

enum RecordingMode: String, CaseIterable, Identifiable {
    case tab, voiceMemo

    var id: String { rawValue }
    var title: String {
        switch self {
        case .tab: return L10n.modeOnline
        case .voiceMemo: return L10n.modeOffline
        }
    }
    var icon: String {
        switch self {
        case .tab: return "globe"
        case .voiceMemo: return "person.2.fill"
        }
    }
    var hint: String {
        switch self {
        case .tab: return L10n.modeOnlineHint
        case .voiceMemo: return L10n.modeOfflineHint
        }
    }
}

/// `countdown` = hitung mundur sebelum rekaman dimulai.
/// `waiting` = menunggu Anda klik "Rekam" di popup ekstensi Chrome.
enum Phase { case idle, countdown, waiting, recording, saving }

/// Jeda hitung mundur sebelum rekaman dimulai (0, 3, atau 5 detik).
enum CountdownDelay: Int, CaseIterable, Identifiable {
    case off = 0, three = 3, five = 5

    var id: Int { rawValue }
    var title: String { L10n.countdownSeconds(rawValue) }
}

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
        case .gabung: return L10n.memoMerged
        case .terpisah: return L10n.memoSeparate
        case .keduanya: return L10n.memoBoth
        }
    }
}

/// Mode transkrip: akurat (beam search) atau cepat (greedy). Disimpan di `memoir.transcriptFast`.
enum TranscriptMode: String, CaseIterable, Identifiable {
    case akurat, cepat
    var id: String { rawValue }
    var title: String {
        switch self {
        case .akurat: return L10n.transcriptModeAccurate
        case .cepat: return L10n.transcriptModeFast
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
        case .native: return L10n.resolutionNative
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
    /// Sudah punya transkrip (file pendamping `.transcript.json`).
    var hasTranscript = false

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
    var title: String {
        switch self {
        case .semua: return L10n.filterAll
        case .audio: return L10n.filterAudio
        case .video: return L10n.filterVideo
        }
    }
}

/// Isi detail rekaman: player + penanda + potong, atau transkripnya.
enum DetailTab: String, CaseIterable, Identifiable {
    case putar = "Putar", transkrip = "Transkrip"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .putar: return L10n.detailPlayTab
        case .transkrip: return L10n.detailTranscriptTab
        }
    }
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

/// Sumber tunggal daftar browser yang dikenali Memoir (baik untuk pengurutan maupun native messaging).
enum Browsers {
    private struct ChromiumEntry {
        let prefix: String
        let shortName: String
        let appSupportDirs: [String]
    }

    /// Browser berbasis Chromium yang bisa memakai ekstensi Memoir, beserta folder datanya di
    /// `~/Library/Application Support`.
    private static let chromiumEntries: [ChromiumEntry] = [
        ChromiumEntry(prefix: "com.google.Chrome", shortName: "Chrome", appSupportDirs: [
            "Google/Chrome", "Google/Chrome Beta", "Google/Chrome Dev", "Google/Chrome Canary",
        ]),
        ChromiumEntry(prefix: "com.microsoft.edgemac", shortName: "Edge", appSupportDirs: ["Microsoft Edge"]),
        ChromiumEntry(prefix: "com.brave.Browser", shortName: "Brave", appSupportDirs: ["BraveSoftware/Brave-Browser"]),
        ChromiumEntry(prefix: "company.thebrowser.Browser", shortName: "Arc", appSupportDirs: ["Arc/User Data"]),
        ChromiumEntry(prefix: "org.chromium.Chromium", shortName: "Chromium", appSupportDirs: ["Chromium"]),
        ChromiumEntry(prefix: "com.vivaldi.Vivaldi", shortName: "Vivaldi", appSupportDirs: ["Vivaldi"]),
        ChromiumEntry(prefix: "com.operasoftware.Opera", shortName: "Opera", appSupportDirs: []),
    ]

    /// Browser non-Chromium yang tetap diprioritaskan di daftar aplikasi.
    private static let otherPrefixes = [
        "com.apple.Safari", "company.thebrowser.", "org.mozilla.",
        "app.zen-browser.", "com.duckduckgo.", "ai.perplexity.comet",
    ]

    private static let prefixes = chromiumEntries.map(\.prefix) + otherPrefixes

    /// Folder data browser berbasis Chromium (relatif ke ~/Library/Application Support).
    static let chromiumAppSupportDirs: [String] = chromiumEntries.flatMap(\.appSupportDirs)
    static let chromiumBundleIDs: [String] = chromiumEntries.map(\.prefix)
    /// Browser tempat Memoir bisa mendaftarkan diri, jadi ekstensinya bisa tersambung.
    static let extensionBundleIDs: [String] = chromiumEntries.filter { !$0.appSupportDirs.isEmpty }.map(\.prefix)

    static func matches(_ bundleID: String) -> Bool {
        prefixes.contains { bundleID.hasPrefix($0) }
    }

    static func isChromium(_ bundleID: String) -> Bool {
        chromiumEntries.contains { bundleID.hasPrefix($0.prefix) }
    }

    static func displayName(for bundleID: String) -> String {
        chromiumEntries.first { bundleID.hasPrefix($0.prefix) }?.shortName ?? "Browser"
    }
}

/// Pembungkus tipis `UserDefaults.standard` supaya pembacaan & penyimpanan preferensi seragam.
enum Prefs {
    static func string(_ key: String) -> String? {
        UserDefaults.standard.string(forKey: key)
    }

    static func bool(_ key: String, default fallback: Bool = false) -> Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool) ?? fallback
    }

    static func strings(_ key: String) -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func raw<T: RawRepresentable>(_ key: String, default fallback: T) -> T {
        guard let value = UserDefaults.standard.object(forKey: key) as? T.RawValue,
              let decoded = T(rawValue: value) else { return fallback }
        return decoded
    }

    static func set(_ key: String, _ value: Any?) {
        UserDefaults.standard.set(value, forKey: key)
    }
}

// MARK: - Penggabungan suara (Online)

/// Penguatan suara mic saat digabung ke hasil rekaman Online (suara meeting selalu 100%).
enum MicMixGain: Double, CaseIterable, Identifiable {
    case half = 0.5, normal = 1.0, louder = 1.5, loudest = 2.0

    var id: Double { rawValue }
    var title: String { "\(Int((rawValue * 100).rounded()))%" }
}

/// Pengaturan penggabungan; dibaca `PostProcessor` saat rekaman selesai.
enum MixSettings {
    static let micGainKey = "memoir.micMixGain"
    static let keepMicStemKey = "memoir.keepMicStem"

    static var micGain: Float { Float(Prefs.raw(micGainKey, default: MicMixGain.normal).rawValue) }
    static var keepMicStem: Bool { Prefs.bool(keepMicStemKey) }
}
