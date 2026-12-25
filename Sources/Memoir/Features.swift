import AppKit
import Carbon.HIToolbox

// MARK: - Penanda momen (chapter marker)

/// Satu momen penting dalam rekaman: detik ke-berapa + label opsional.
struct Marker: Codable, Hashable, Identifiable {
    var id = UUID()
    var time: Double
    var label: String?

    var timeText: String { Marker.format(time) }

    static func format(_ seconds: Double) -> String {
        let t = max(Int(seconds.rounded(.down)), 0)
        return t >= 3600
            ? String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
            : String(format: "%02d:%02d", t / 60, t % 60)
    }
}

/// Penanda disimpan di file pendamping tersembunyi di sebelah rekamannya:
/// `Memoir ….mp4` -> `.Memoir ….mp4.markers.json`. File asli tidak diubah.
enum MarkerStore {
    static func url(for file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent("." + file.lastPathComponent + ".markers.json")
    }

    static func load(for file: URL) -> [Marker] {
        guard let data = try? Data(contentsOf: url(for: file)),
              let markers = try? JSONDecoder().decode([Marker].self, from: data) else { return [] }
        return markers.sorted { $0.time < $1.time }
    }

    static func save(_ markers: [Marker], for file: URL) {
        let target = url(for: file)
        if markers.isEmpty {
            try? FileManager.default.removeItem(at: target)
            return
        }
        do {
            try JSONEncoder().encode(markers.sorted { $0.time < $1.time }).write(to: target, options: .atomic)
        } catch {
            Log.capture.error("menyimpan penanda gagal: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func count(for file: URL) -> Int { load(for: file).count }
}

// MARK: - Shortcut global

/// Shortcut keyboard yang bekerja di aplikasi mana pun (Carbon hot key; tidak butuh izin Accessibility).
final class HotKeys {
    enum Action: UInt32, CaseIterable {
        case toggleRecord = 1, togglePause, toggleMute, mark, toggleAnnotate, toggleNotch, toggleCue

        var title: String {
            switch self {
            case .toggleRecord: return L10n.hotkeyToggleRecord
            case .togglePause: return L10n.hotkeyTogglePause
            case .toggleMute: return L10n.hotkeyToggleMute
            case .mark: return L10n.hotkeyMark
            case .toggleAnnotate: return L10n.hotkeyToggleAnnotate
            case .toggleNotch: return L10n.hotkeyToggleNotch
            case .toggleCue: return L10n.hotkeyToggleCue
            }
        }
    }

    struct Combo {
        let keyCode: UInt32
        let modifiers: UInt32
        let display: String
    }

    static let combos: [Action: Combo] = [
        .toggleRecord: Combo(keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥R"),
        .togglePause: Combo(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥P"),
        .toggleMute: Combo(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥M"),
        .mark: Combo(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | shiftKey), display: "⌘⇧M"),
        .toggleAnnotate: Combo(keyCode: UInt32(kVK_ANSI_D), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥D"),
        .toggleNotch: Combo(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥Space"),
        .toggleCue: Combo(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥C"),
    ]

    /// Dipanggil di main thread.
    var onAction: ((Action) -> Void)?
    /// Shortcut yang gagal didaftarkan (biasanya karena sudah dipakai aplikasi lain).
    private(set) var failed: [Action] = []

    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?

    func register() {
        unregister()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotKey = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            guard status == noErr, let action = Action(rawValue: hotKey.id) else { return OSStatus(eventNotHandledErr) }
            let me = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
            me.onAction?(action)
            return noErr
        }, 1, &spec, context, &handler)

        failed = []
        for action in Action.allCases {
            guard let combo = Self.combos[action] else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x4D45_4D52), id: action.rawValue) // 'MEMR'
            if RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                refs.append(ref)
            } else {
                failed.append(action)
            }
        }
    }

    func unregister() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
