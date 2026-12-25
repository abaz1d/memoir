import AppKit
import SwiftUI

// Status sambungan ekstensi per browser, untuk halaman Browser di Pengaturan.

/// Satu browser yang ekstensinya sedang tersambung. Tiap profil punya sambungan sendiri, di sini sudah digabung.
struct BrowserLink: Equatable {
    let bundleID: String
    var profiles: Int
    var tabs: Int
    /// Versi ekstensi terlama di antara profilnya; nil bila belum dilaporkan.
    var version: String?

    static func merge(_ connections: [BrowserLink]) -> [BrowserLink] {
        var byBundle: [String: BrowserLink] = [:]
        for link in connections {
            guard var known = byBundle[link.bundleID] else {
                byBundle[link.bundleID] = link
                continue
            }
            known.profiles += link.profiles
            known.tabs += link.tabs
            if let version = link.version, known.version.map({ isOlder(version, than: $0) }) ?? true {
                known.version = version
            }
            byBundle[link.bundleID] = known
        }
        return byBundle.values.sorted { $0.bundleID < $1.bundleID }
    }

    static func isOlder(_ version: String, than other: String) -> Bool {
        version.compare(other, options: .numeric) == .orderedAscending
    }

    /// Versi ekstensi yang dibawa aplikasi ini.
    static let bundledVersion: String? = {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("ChromeExtension/manifest.json"),
              let data = try? Data(contentsOf: url),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return manifest["version"] as? String
    }()
}

/// Keadaan satu browser di daftar.
enum BrowserState: Equatable {
    case connected(tabs: Int, profiles: Int)
    /// Tersambung, tapi ekstensinya versi lama.
    case outdated(installed: String, latest: String)
    /// Browsernya terbuka, ekstensinya belum terpasang atau belum menyambung.
    case notConnected
    /// Browsernya tertutup, jadi belum bisa diketahui.
    case closed

    static func of(_ link: BrowserLink?, running: Bool, latest: String?) -> BrowserState {
        guard let link else { return running ? .notConnected : .closed }
        if let installed = link.version, let latest, BrowserLink.isOlder(installed, than: latest) {
            return .outdated(installed: installed, latest: latest)
        }
        return .connected(tabs: link.tabs, profiles: link.profiles)
    }
}

/// Daftar browser yang terpasang di Mac ini beserta status ekstensinya.
struct BrowserStatusList: View {
    @ObservedObject var model: RecorderModel
    @State private var installed: [String] = []
    @State private var running: Set<String> = []

    /// Yang tersambung selalu tampil, juga bila bukan salah satu yang dikenali (mis. Chrome Beta).
    private var bundles: [String] {
        let linked = model.browserLinks.map(\.bundleID)
        return linked + installed.filter { !linked.contains($0) }
    }

    var body: some View {
        Group {
            if bundles.isEmpty {
                Text(L10n.browserNoneInstalled)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 14)
            } else {
                ForEach(Array(bundles.enumerated()), id: \.element) { index, bundle in
                    if index > 0 { SettingsLine(inset: 44) }
                    BrowserStatusRow(bundleID: bundle,
                                     state: .of(model.browserLinks.first { $0.bundleID == bundle },
                                                running: running.contains(bundle), latest: BrowserLink.bundledVersion))
                }
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refresh() }
    }

    private func refresh() {
        model.refreshBridgeInfo()
        installed = Browsers.extensionBundleIDs.filter {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
        }
        running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }
}

private struct BrowserStatusRow: View {
    let bundleID: String
    let state: BrowserState

    private var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }

    /// Nama lengkap dari aplikasinya, supaya Chrome dan Chrome Beta bisa dibedakan.
    private var name: String {
        appURL.map { $0.deletingPathExtension().lastPathComponent } ?? Browsers.displayName(for: bundleID)
    }

    private var detail: String {
        switch state {
        case .connected(let tabs, let profiles): return L10n.browserConnectedDetail(tabs: tabs, profiles: profiles)
        case .outdated(let installed, let latest): return L10n.browserOutdatedDetail(installed: installed, latest: latest)
        case .notConnected: return L10n.browserNotConnectedDetail
        case .closed: return L10n.browserClosedDetail
        }
    }

    private var status: (title: String, icon: String, strong: Bool) {
        switch state {
        case .connected: return (L10n.browserConnected, "checkmark.circle.fill", true)
        case .outdated: return (L10n.browserOutdated, "arrow.clockwise.circle.fill", true)
        case .notConnected: return (L10n.browserNotConnected, "circle.dashed", false)
        case .closed: return (L10n.browserClosed, "moon.zzz", false)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let appURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path)).resizable().interpolation(.high)
                } else {
                    Image(systemName: "globe").font(.system(size: 18)).foregroundColor(.white.opacity(0.8))
                }
            }
            .frame(width: 32, height: 32)
            .opacity(state == .closed ? 0.55 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                Image(systemName: status.icon).font(.system(size: 12, weight: .semibold))
                Text(status.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .foregroundColor(.white.opacity(status.strong ? 1 : 0.65))
            .fixedSize()
        }
        .padding(.vertical, 12)
        .animation(.easeOut(duration: 0.18), value: state)
        .accessibilityElement(children: .combine)
    }
}
