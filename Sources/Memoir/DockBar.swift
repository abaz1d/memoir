import AppKit
import ServiceManagement
import SwiftUI

/// Halaman yang bisa dipilih dari dock di bawah panel notch.
enum DockTab: Int, CaseIterable, Identifiable {
    case home, online, offline, library, mirror, settings

    /// Yang tampil di dock. Pengaturan ada di kanan atas panel, tapi tetap bisa dibuka dengan ⌘6.
    static let docked: [DockTab] = [.home, .online, .offline, .library, .mirror]

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .home: return L10n.homeTitle
        case .online: return L10n.modeOnline
        case .offline: return L10n.modeOffline
        case .library: return L10n.recordingsTitle
        case .mirror: return L10n.cameraTitle
        case .settings: return L10n.settingsTitle
        }
    }
    /// Penjelasan singkat di tooltip.
    var hint: String {
        switch self {
        case .home: return L10n.tipHome
        case .online: return L10n.tipOnline
        case .offline: return L10n.tipOffline
        case .library: return L10n.tipLibrary
        case .mirror: return L10n.tipCamera
        case .settings: return L10n.settingsTitle
        }
    }
    var icon: String {
        switch self {
        case .home: return "house"
        case .online: return RecordingMode.tab.icon
        case .offline: return RecordingMode.voiceMemo.icon
        case .library: return "list.bullet"
        case .mirror: return "person.crop.square"
        case .settings: return "gearshape"
        }
    }
}

extension RecorderModel {
    static let dockGap: CGFloat = 8
    static let dockHeight: CGFloat = 42

    /// Dock tampil selama tidak merekam; saat merekam kontrolnya sudah ada di panel.
    var showsDock: Bool { expanded && phase == .idle }
    /// Tambahan tinggi area aktif di bawah panel (jarak + dock).
    var dockExtent: CGFloat { showsDock ? annotationTrayExtent + Self.dockGap + Self.dockHeight : 0 }
    /// Tempat untuk alat gambar di sela panel dan dock.
    var annotationTrayExtent: CGFloat {
        showsDock && showsAnnotationTools ? Self.dockGap + Self.annotationTrayHeight : 0
    }

    var dockTab: DockTab {
        if showingLibrary { return .library }
        if showingMirror { return .mirror }
        if showingHome { return .home }
        return mode == .tab ? .online : .offline
    }

    func selectDockTab(_ tab: DockTab) {
        guard phase == .idle else { return }
        if tab == dockTab {
            // Klik lagi "Rekaman" saat detail terbuka = kembali ke daftar.
            if tab == .library { openedRecording = nil }
            return
        }
        switch tab {
        case .home, .online, .offline:
            if showingLibrary { showingLibrary = false }
            if showingMirror { showingMirror = false }
            // Mode diganti dulu, supaya pratinjau mic tidak sempat menyala untuk halaman yang lama.
            if tab != .home { mode = tab == .online ? .tab : .voiceMemo }
            showingHome = tab == .home
        case .library: showingLibrary = true
        case .mirror: showingMirror = true
        case .settings: openSettings()
        }
    }

    /// Pengaturan punya jendela sendiri; notch ditutup supaya tidak menghalangi.
    func openSettings() {
        NotificationCenter.default.post(name: .memoirOpenSettings, object: nil)
        if expanded { onToggleNotch?() }
    }

    /// Pekerjaan transkrip yang ditampilkan di notch saat tertutup.
    var collapsedTranscript: TranscriptJob? {
        phase == .idle ? TranscriptJob.mostAdvanced(in: Array(transcriptJobs.values)) : nil
    }

    // MARK: - Bagikan & buka saat login

    func airDrop(_ file: RecordingFile) {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: [file.url]) else {
            message = L10n.airDropUnavailable
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: [file.url])
    }

    func setLaunchAtLogin(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            message = L10n.launchAtLoginFailed(error.localizedDescription)
        }
        if on, service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        launchAtLogin = service.status == .enabled
    }
}

extension TranscriptJob {
    /// Pekerjaan yang paling maju: berjalan > mengunduh > menyiapkan > antre. Yang gagal diabaikan.
    static func mostAdvanced(in jobs: [TranscriptJob]) -> TranscriptJob? {
        jobs.filter { !$0.isFailed }.max { $0.rank < $1.rank }
    }

    /// Persen untuk ditampilkan; nil bila tahapnya tidak punya persentase.
    var percent: Int? {
        switch self {
        case .downloading(let progress), .running(let progress): return Int(min(max(progress, 0), 1) * 100)
        case .queued, .preparing, .failed: return nil
        }
    }

    private var rank: Double {
        switch self {
        case .failed: return -1
        case .queued: return 0
        case .preparing: return 1
        case .downloading(let progress): return 2 + min(max(progress, 0), 1) * 0.9
        case .running(let progress): return 3 + min(max(progress, 0), 1)
        }
    }
}

/// Dock kapsul yang melayang terpisah di bawah panel: halaman di kiri, alat cepat di kanan.
struct DockBar: View {
    @ObservedObject var model: RecorderModel
    @ObservedObject private var annotation: AnnotationModel
    @ObservedObject private var bubble = CameraBubbleController.shared
    @ObservedObject private var cue = CueCardController.shared
    @Namespace private var pill

    init(model: RecorderModel) {
        self.model = model
        self.annotation = model.annotation
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(DockTab.docked) { tab in tabButton(tab) }
            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 1, height: 16)
                .padding(.horizontal, 6)
            toolButton("doc.text", on: cue.isVisible,
                       label: L10n.cueTitle, help: L10n.cueHelp) { cue.toggle() }
            toolButton("scribble.variable", on: annotation.isActive,
                       label: L10n.annotateTitle, help: L10n.annotateHelp) { model.toggleAnnotation() }
            toolButton("web.camera", on: bubble.isVisible,
                       label: L10n.bubbleTitle, help: L10n.bubbleHelp) { bubble.toggle() }
            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 1, height: 16)
                .padding(.horizontal, 6)
            toolButton("power", on: false, label: L10n.menuQuit, help: L10n.menuQuit) { QuitController.shared.ask(model) }
        }
        .padding(.horizontal, 6)
        .frame(height: RecorderModel.dockHeight)
        .background(Capsule().fill(Color.black))
        .hairline(Capsule())
        .fixedSize()
        .animation(Motion.spring, value: model.dockTab)
    }

    private func tabButton(_ tab: DockTab) -> some View {
        let selected = model.dockTab == tab
        return Button { model.selectDockTab(tab) } label: {
            HStack(spacing: 6) {
                Image(systemName: tab.icon).font(.system(size: 12, weight: .medium))
                    .symbolEffect(.bounce, value: selected)
                if selected {
                    Text(tab.title)
                        .font(.system(size: 12, weight: .semibold))
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .foregroundColor(.white.opacity(selected ? 1 : 0.55))
            .padding(.horizontal, selected ? 14 : 12)
            .frame(height: 30)
            .background {
                if selected {
                    Capsule().fill(Color.white.opacity(0.16))
                        .matchedGeometryEffect(id: "dock", in: pill)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.notch)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .tip("\(tab.title)\n\(tab.hint) (⌘\(tab.rawValue + 1))")
    }

    private func toolButton(_ icon: String, on: Bool, label: String, help: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .symbolEffect(.bounce, value: on)
                .foregroundColor(on ? .black : .white.opacity(0.55))
                .frame(width: 34, height: 30)
                .background(Capsule().fill(Color.white.opacity(on ? 0.9 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(.notch)
        .animation(.easeOut(duration: 0.15), value: on)
        .accessibilityLabel(label)
        .tip(help)
    }
}
