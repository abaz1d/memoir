import AppKit
import ApplicationServices
import AVFoundation
import ScreenCaptureKit

extension RecorderModel {
    // MARK: - Sumber rekaman (layar / aplikasi / jendela / tab)

    private static var screenPermissionMessage: String { L10n.screenPermissionMessage }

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

                if let opened = self.openedApp, let openedApp = self.apps.first(where: { $0.id == opened }) {
                    if let wid = self.openedWindow,
                       !openedApp.windows.contains(where: { $0.id == wid }) {
                        self.openedWindow = nil
                    }
                } else {
                    self.openedApp = nil
                    self.openedWindow = nil
                }
                self.pruneThumbnails()
                self.refreshThumbnails(force: promptIfNeeded)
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
        Task {
            let listening = await bridge.restart()
            refreshBridgeInfo()
            if listening {
                message = L10n.bridgeReadyMessage
            } else {
                message = L10n.bridgeSocketFailedMessage
            }
        }
    }

    func refreshBridgeInfo() {
        let names = bridge.registeredIn.map { dir -> String in
            let parts = dir.split(separator: "/").map(String.init)
            return parts.last == "User Data" ? parts[0] : (parts.last ?? dir)
        }
        let conns = bridge.connectionSummary
        let info = [
            L10n.bridgeRegisteredLine(names),
            L10n.bridgeListeningLine(bridge.isListening),
            L10n.bridgeConnectedLine(conns),
        ]
        if bridgeInfo != info { bridgeInfo = info }
        let links = bridge.links
        if browserLinks != links { browserLinks = links }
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

    func openedWindowItem(in app: AppItem) -> WindowItem? {
        guard let wid = openedWindow else { return nil }
        return app.windows.first { $0.id == wid }
    }

    struct AppTabPartitions {
        let key: String
        let byWindowID: [CGWindowID: [BrowserTab]]
        let unmatchedTabs: [BrowserTab]
    }

    /// Petakan tab browser ke masing-masing `WindowItem` di macOS lewat kecocokan frame jendela
    /// dan judul tab aktif. Jendela dari profil lain (tanpa ekstensi) tidak akan dipasangkan paksa.
    func tabPartitions(for app: AppItem) -> AppTabPartitions? {
        guard let source = tabSource(for: app) else { return nil }
        let winMetas = Dictionary((browserWindows[source.key] ?? []).map { ($0.id, $0) },
                                  uniquingKeysWith: { first, _ in first })

        var grouped: [(cwinID: Int, tabs: [BrowserTab])] = []
        var posByCWin: [Int: Int] = [:]
        for tab in source.tabs {
            if let idx = posByCWin[tab.windowID] {
                grouped[idx].tabs.append(tab)
            } else {
                posByCWin[tab.windowID] = grouped.count
                grouped.append((tab.windowID, [tab]))
            }
        }

        struct Candidate { let cwinID: Int; let wid: CGWindowID; let score: Int }
        var candidates: [Candidate] = []

        for group in grouped {
            let activeTitle = (group.tabs.first(where: \.active)?.title ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let meta = winMetas[group.cwinID]

            for w in app.windows {
                var score = 0
                if let meta, meta.width > 0, meta.height > 0 {
                    let f = meta.frame
                    let wf = w.window.frame
                    let dx = abs(f.origin.x - wf.origin.x)
                    let dy = abs(f.origin.y - wf.origin.y)
                    let dw = abs(f.width - wf.width)
                    let dh = abs(f.height - wf.height)
                    if dx <= 4 && dy <= 4 && dw <= 4 && dh <= 4 {
                        score += 100
                    } else if dx <= 16 && dy <= 16 && dw <= 16 && dh <= 16 {
                        score += 40
                    }
                }

                let titleScore = Self.browserTitleScore(windowTitle: w.title, activeTitle: activeTitle)
                score += titleScore

                if score > 0 {
                    candidates.append(Candidate(cwinID: group.cwinID, wid: w.id, score: score))
                }
            }
        }

        candidates.sort { $0.score > $1.score }
        var usedCWin = Set<Int>()
        var usedWID = Set<CGWindowID>()
        var matchedCWinToWID: [Int: CGWindowID] = [:]

        for c in candidates where !usedCWin.contains(c.cwinID) && !usedWID.contains(c.wid) {
            usedCWin.insert(c.cwinID)
            usedWID.insert(c.wid)
            matchedCWinToWID[c.cwinID] = c.wid
        }

        var byWindowID: [CGWindowID: [BrowserTab]] = [:]
        var unmatched: [BrowserTab] = []
        for group in grouped {
            if let wid = matchedCWinToWID[group.cwinID] {
                byWindowID[wid] = group.tabs
            } else {
                unmatched.append(contentsOf: group.tabs)
            }
        }
        // Bila browser hanya punya 1 jendela macOS dan 1 kelompok tab Chrome, pasangkan langsung ke jendela itu.
        if byWindowID.isEmpty, app.windows.count == 1, grouped.count == 1, let onlyWindow = app.windows.first {
            byWindowID[onlyWindow.id] = grouped[0].tabs
            unmatched.removeAll()
        }
        return AppTabPartitions(key: source.key, byWindowID: byWindowID, unmatchedTabs: unmatched)
    }

    private static func cleanBrowserTitle(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" 🔊", " 🔇", " - Google Chrome", " - Audio playing"] {
            if s.hasSuffix(suffix) {
                s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return s
    }

    private static func browserTitleScore(windowTitle: String, activeTitle: String) -> Int {
        let wt = cleanBrowserTitle(windowTitle)
        let at = cleanBrowserTitle(activeTitle)
        guard !wt.isEmpty, !at.isEmpty else { return 0 }
        if wt == at { return 80 }
        if wt.hasPrefix(at) || at.hasPrefix(wt) { return 60 }
        // Tangani judul yang dipotong macOS di tengah dengan elipsis "…" (mis. "(…icial Lyric Video)").
        if let ellipsisIdx = wt.firstIndex(of: "…") {
            let lead = String(wt[..<ellipsisIdx])
            if lead.count >= 10, at.hasPrefix(lead) { return 55 }
        }
        if wt.localizedCaseInsensitiveContains(at) || at.localizedCaseInsensitiveContains(wt) { return 35 }
        let common = zip(wt, at).prefix { $0 == $1 }.count
        if common >= 14 { return 45 }
        return 0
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
            return displays.first { $0.id == id }.map { L10n.selectedDisplay($0.name) }
        case .app(let pid):
            return apps.first { $0.id == pid }.map { L10n.selectedApp($0.name) }
        case .window(let wid):
            return apps.flatMap(\.windows).first { $0.id == wid }.map { L10n.selectedWindow($0.title) }
        case .tab(let bundle, let tabID):
            return browserTabs[bundle]?.first { $0.id == tabID }.map { L10n.selectedTab($0.title) }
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

    func cancelThumbnails() {
        thumbTask?.cancel()
        thumbTask = nil
    }

    /// Ambil gambar kecil hanya untuk sumber yang sedang tampil (macOS 14+). Dibatasi supaya hemat CPU/GPU.
    func refreshThumbnails(force: Bool = false) {
        guard #available(macOS 14.0, *) else { return }
        guard expanded, phase == .idle else { return }
        // Di Beranda gambarnya hampir tidak tampil, jadi cukup disegarkan sesekali.
        let maxAge: TimeInterval = showingHome ? 60 : 5
        guard force || Date().timeIntervalSince(thumbsAt) > maxAge else { return }
        thumbsAt = Date()
        thumbTask?.cancel()
        let displays = self.displays
        let apps = self.apps
        let tab = self.pickerTab
        let openedPID = self.openedApp
        let me = shareable?.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier } ?? []
        thumbTask = Task {
            if tab == .screens {
                for item in displays {
                    if Task.isCancelled { return }
                    let filter = SCContentFilter(display: item.display, excludingApplications: me, exceptingWindows: [])
                    let size = CGSize(width: item.display.width, height: item.display.height)
                    if let image = await Self.snapshot(filter, size: size) {
                        thumbnails[Self.thumbKey(.display(item.id))] = image
                    }
                }
                return
            }

            if let openedPID, let app = apps.first(where: { $0.id == openedPID }) {
                for window in app.windows {
                    if Task.isCancelled { return }
                    let filter = SCContentFilter(desktopIndependentWindow: window.window)
                    if let image = await Self.snapshot(filter, size: window.window.frame.size) {
                        thumbnails[Self.thumbKey(.window(window.id))] = image
                    }
                }
                if let biggest = Self.biggestWindow(app), let image = thumbnails[Self.thumbKey(.window(biggest.id))] {
                    thumbnails[Self.thumbKey(.app(app.id))] = image
                }
                return
            }

            // Grid aplikasi utama: cukup 1 jendela terbesar per aplikasi.
            for app in apps {
                if Task.isCancelled { return }
                guard let biggest = Self.biggestWindow(app) else { continue }
                let filter = SCContentFilter(desktopIndependentWindow: biggest.window)
                if let image = await Self.snapshot(filter, size: biggest.window.frame.size) {
                    thumbnails[Self.thumbKey(.window(biggest.id))] = image
                    thumbnails[Self.thumbKey(.app(app.id))] = image
                }
            }
        }
    }

    @available(macOS 14.0, *)
    private static func snapshot(_ filter: SCContentFilter, size: CGSize) async -> NSImage? {
        guard size.width > 1, size.height > 1 else { return nil }
        let config = SCStreamConfiguration()
        let width = 280.0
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

    func updateTabs(bundle: String, tabs: [BrowserTab]?, windows: [BrowserWindow]? = nil) {
        defer { refreshBridgeInfo() }
        // Chrome mengirim ulang daftar yang sama berkali-kali; hanya perubahan nyata yang menggambar ulang notch.
        let sorted = tabs?.sorted { ($0.windowID, $0.index) < ($1.windowID, $1.index) }
        if browserTabs[bundle] != sorted { browserTabs[bundle] = sorted }
        if windows != nil || tabs == nil, browserWindows[bundle] != windows { browserWindows[bundle] = windows }
        if let selected = selectedSource, case .tab = selected, !isAvailable(selected) {
            selectedSource = nil
        }
        // Segarkan judul SCWindow jendela browser saat tab aktif berubah agar pemetaan ke window tetap akurat.
        if expanded, phase == .idle,
           let opened = openedAppItem, tabSource(for: opened)?.key == bundle {
            refreshSources()
        }
    }

    private static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }
    }

    private static func displayName(_ display: SCDisplay, index: Int) -> String {
        screen(for: display.displayID)?.localizedName ?? L10n.fallbackDisplayName(index + 1)
    }

    /// Layar tempat jendela terbesar aplikasi berada.
    private func display(for app: AppItem) -> SCDisplay? {
        if let frame = Self.biggestWindow(app)?.window.frame {
            let mid = CGPoint(x: frame.midX, y: frame.midY)
            if let hit = displays.first(where: { $0.display.frame.contains(mid) }) { return hit.display }
        }
        return displays.first?.display
    }

    struct CaptureTarget {
        let filter: SCContentFilter
        let pointSize: CGSize
        var scale: CGFloat
        /// Mode aplikasi (video): jendela yang direkam, supaya bisa diikuti bila pindah jendela.
        var followed: (pid: pid_t, windowID: CGWindowID)?
        /// Target koordinat untuk komposit corat-coret di CaptureEngine.
        var annotationTarget: AnnotationTarget = .none
        var displayID: CGDirectDisplayID? = nil
    }

    /// Filter + ukuran (point) + skala dari daftar jendela terbaru, skala diturunkan sesuai pilihan resolusi.
    ///
    /// Aplikasi & jendela direkam per jendela (`desktopIndependentWindow`), bukan per layar: isinya tetap
    /// terekam walau jendela tertutup jendela lain, aplikasinya tidak fokus, atau dipindah ke monitor lain.
    /// Filter per layar hanya melihat apa yang tampil di layar itu, jadi hasilnya hitam begitu jendela
    /// pindah ke Space/desktop lain, layar penuh, atau monitor lain.
    func liveCaptureTarget(for source: SourceID, video: Bool) async -> CaptureTarget? {
        // Posisi, Space, dan layar jendela bisa sudah berubah sejak pemilih sumber dibuka.
        if let fresh = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) {
            shareable = fresh
        }
        let windows = shareable?.windows ?? []
        var target: CaptureTarget?
        switch source {
        case .app(let pid) where video:
            if let window = Self.primaryWindow(of: pid, in: windows) {
                target = CaptureTarget(filter: SCContentFilter(desktopIndependentWindow: window),
                                       pointSize: window.frame.size, scale: scale(for: window.frame),
                                       followed: (pid, window.windowID),
                                       annotationTarget: .window(window.windowID),
                                       displayID: displayID(for: window.frame))
            }
        case .window(let wid) where video:
            guard let window = windows.first(where: { $0.windowID == wid })
                    ?? apps.flatMap(\.windows).first(where: { $0.id == wid })?.window else { return nil }
            target = CaptureTarget(filter: SCContentFilter(desktopIndependentWindow: window),
                                   pointSize: window.frame.size, scale: scale(for: window.frame),
                                   annotationTarget: .window(window.windowID),
                                   displayID: displayID(for: window.frame))
        case .window(let wid):
            guard let window = windows.first(where: { $0.windowID == wid })
                    ?? apps.flatMap(\.windows).first(where: { $0.id == wid })?.window else { return nil }
            target = CaptureTarget(filter: SCContentFilter(desktopIndependentWindow: window),
                                   pointSize: window.frame.size, scale: scale(for: window.frame))
        default:
            break
        }
        // Layar penuh, mode audio saja (suara selalu per aplikasi), atau aplikasi tanpa jendela yang bisa dipakai.
        if target == nil, let native = nativeCaptureFilter(for: source) {
            var ann: AnnotationTarget = .none
            var did: CGDirectDisplayID? = nil
            if video {
                switch source {
                case .display(let id):
                    if let d = displays.first(where: { $0.id == id }) {
                        ann = .display(d.display.frame)
                        did = id
                    }
                case .app(let pid):
                    if let app = apps.first(where: { $0.id == pid }), let d = display(for: app) {
                        ann = .display(d.frame)
                        did = d.displayID
                    }
                default: break
                }
            }
            target = CaptureTarget(filter: native.0, pointSize: native.1, scale: native.2,
                                   annotationTarget: ann, displayID: did)
        }
        guard var result = target else { return nil }
        if let maxHeight = resolution.maxHeight, result.pointSize.height * result.scale > maxHeight {
            result.scale = maxHeight / max(result.pointSize.height, 1)
        }
        return result
    }

    /// Skala retina layar tempat bingkai (koordinat global, kiri-atas) berada.
    private func scale(for frame: CGRect) -> CGFloat {
        let maxScale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        guard let did = displayID(for: frame) else { return maxScale }
        return Self.screen(for: did)?.backingScaleFactor ?? maxScale
    }

    private func displayID(for frame: CGRect) -> CGDirectDisplayID? {
        let mid = CGPoint(x: frame.midX, y: frame.midY)
        return shareable?.displays.first(where: { $0.frame.contains(mid) })?.displayID
            ?? displays.first?.id
    }

    /// Jendela utama aplikasi: jendela terdepannya bila sedang tampil, selain itu yang tampil & terbesar.
    private static func primaryWindow(of pid: pid_t, in windows: [SCWindow]) -> SCWindow? {
        let candidates = windows.filter { w in
            w.owningApplication?.processID == pid && w.windowLayer == 0
                && w.frame.width >= 160 && w.frame.height >= 120
                && (w.isOnScreen || !(w.title ?? "").isEmpty)
        }
        if let front = frontWindow(of: pid), let hit = candidates.first(where: { $0.windowID == front.id }) {
            return hit
        }
        return candidates.max { a, b in
            (a.isOnScreen ? 1 : 0, a.frame.width * a.frame.height) < (b.isOnScreen ? 1 : 0, b.frame.width * b.frame.height)
        }
    }

    /// Jendela normal terdepan milik aplikasi di Space yang sedang tampil (urutan depan-ke-belakang).
    private static func frontWindow(of pid: pid_t) -> (id: CGWindowID, frame: CGRect)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? Int) == Int(pid),
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  ((info[kCGWindowAlpha as String] as? Double) ?? 1) > 0,
                  let number = info[kCGWindowNumber as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width >= 160, frame.height >= 120 else { continue }
            return (CGWindowID(number), frame)
        }
        return nil
    }

    /// Mode aplikasi: bila Anda pindah ke jendela lain milik aplikasi yang sama (mis. jendela Chrome kedua),
    /// rekaman ikut pindah. Dialog kecil (kurang dari setengah luas jendela sekarang) diabaikan.
    /// Saat aplikasinya ada di Space/monitor lain, tidak ada jendela terdepan, jadi jendela lama tetap direkam.
    func startWindowFollower(pid: pid_t, windowID: CGWindowID) {
        windowFollower?.cancel()
        let startArea = shareable?.windows.first { $0.windowID == windowID }
            .map { $0.frame.width * $0.frame.height } ?? 0
        windowFollower = Task { [weak self] in
            var current = windowID
            var currentArea = startArea
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                guard let front = Self.frontWindow(of: pid), front.id != current else { continue }
                let area = front.frame.width * front.frame.height
                guard area >= currentArea * 0.5 else { continue }
                guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
                      let window = content.windows.first(where: { $0.windowID == front.id }) else { continue }
                guard let self, self.phase == .recording, !Task.isCancelled else { return }
                await self.engine.updateFilter(SCContentFilter(desktopIndependentWindow: window))
                self.activeAnnotationTarget = .window(front.id)
                self.activeAnnotationDisplayID = self.displayID(for: window.frame)
                self.syncCaptureAnnotations()
                current = front.id
                currentArea = area
            }
        }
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

    /// Judul tab/jendela/aplikasi yang aman dipakai sebagai nama file.
    func contextTitle(for source: SourceID?) -> String? {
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

    /// Pratinjau diklik: tampilkan yang sedang direkam. Notch ditutup supaya tidak menghalanginya;
    /// untuk Layar penuh itu saja sudah cukup.
    func openRecordingSource() {
        focusRecordingSource()
        if expanded { onToggleNotch?() }
    }

    /// Yang direkam adalah layar, bukan aplikasi/jendela/tab.
    var isRecordingDisplay: Bool {
        if case .display = activeSource { return true }
        return false
    }

    /// Memoir hampir tidak pernah jadi aplikasi aktif, dan sejak macOS 14 `activate()` dari aplikasi yang
    /// tidak aktif bisa diabaikan. Membukanya lewat NSWorkspace (seperti klik ikon Dock) selalu berhasil,
    /// termasuk memunculkan jendela yang ter-minimize.
    private func bringForward(_ app: NSRunningApplication) {
        guard let url = app.bundleURL else {
            app.activate()
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    /// Membawa fokus langsung ke aplikasi, jendela, atau tab browser yang sedang direkam.
    func focusRecordingSource() {
        guard let source = activeSource else { return }
        switch source {
        case .tab(let bundleID, let tabID):
            if let req = tabSession?.requestID {
                bridge.focusTab(tabID: tabID, requestID: req)
            }
            if let browser = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first { bringForward(browser) }
        case .app(let pid):
            activateAndRestoreApp(pid: pid, windowTitle: nil)
        case .window(let wid):
            let scWin = apps.flatMap(\.windows).first(where: { $0.id == wid })?.window
                ?? shareable?.windows.first(where: { $0.windowID == wid })
            guard let pid = scWin?.owningApplication?.processID else { return }
            activateAndRestoreApp(pid: pid, windowTitle: scWin?.title)
        case .display:
            break
        }
    }

    private func activateAndRestoreApp(pid: pid_t, windowTitle: String?) {
        if let running = NSRunningApplication(processIdentifier: pid) {
            if running.isHidden { running.unhide() }
            bringForward(running)
        }
        // Tanpa memicu dialog Accessibility: hanya un-minimize & naikkan jendela spesifik jika izin sudah aktif.
        guard AXIsProcessTrusted() else { return }
        let appEl = AXUIElementCreateApplication(pid)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &ref) == .success,
              let axWindows = ref as? [AXUIElement] else { return }
        let target: AXUIElement?
        if let windowTitle, !windowTitle.isEmpty {
            target = axWindows.first { win in
                var tRef: CFTypeRef?
                return AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &tRef) == .success
                    && (tRef as? String) == windowTitle
            } ?? axWindows.first
        } else {
            target = axWindows.first
        }
        if let target {
            AXUIElementSetAttributeValue(target, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementPerformAction(target, kAXRaiseAction as CFString)
        }
    }

    // MARK: - Mikrofon

    func refreshMics(syncPreview: Bool = true) {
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
        if syncPreview { updateMicPreview() }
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

    /// Mikrofon aktif pertama yang dipakai untuk pratinjau intensitas & pengaturan volume input.
    var targetPreviewMicID: String? {
        if mode == .tab { return onlineMicEffectiveID }
        return selectedMicIDs.first { id in mics.contains { $0.id == id } } ?? mics.first?.id
    }

    /// Mic Online yang benar-benar dipakai: pilihan pengguna bila masih terhubung, kalau tidak default sistem.
    var onlineMicEffectiveID: String? {
        if let id = onlineMicID, mics.contains(where: { $0.id == id }) { return id }
        return mics.first(where: \.isDefault)?.id ?? mics.first?.id
    }

    var onlineMicName: String {
        guard let id = onlineMicEffectiveID, let mic = mics.first(where: { $0.id == id }) else {
            return L10n.systemDefaultMic
        }
        return mic.name
    }

    /// Perangkat mic untuk rekaman Online: pilihan pengguna bila ada, kalau tidak default sistem.
    func onlineMicDevice() -> AVCaptureDevice? {
        if let id = onlineMicID, let device = AVCaptureDevice(uniqueID: id) { return device }
        return AVCaptureDevice.default(for: .audio)
    }

    /// Nama mikrofon yang sedang dipantau pada meter pratinjau Offline.
    var previewMicName: String? {
        guard let id = targetPreviewMicID else { return nil }
        return mics.first { $0.id == id }?.name
    }

    /// Nyalakan pemantauan level & kontrol volume input hanya saat tab Offline tampil dalam kondisi idle.
    func updateMicPreview() {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        if micPermission != status { micPermission = status }

        let showingMicPanel = expanded
            && phase == .idle
            && !isStarting
            && (mode == .voiceMemo || (mode == .tab && onlineMic))
            && !showingLibrary
            && !showingMirror
            && !showingHome
            && !mics.isEmpty

        if showingMicPanel, let targetID = targetPreviewMicID {
            syncMicVolumeObserver(for: targetID)
        } else {
            clearMicVolumeObserver()
        }

        guard showingMicPanel, status == .authorized, let targetID = targetPreviewMicID else {
            micMonitor.stop()
            micPreviewLevel.value = 0
            if isMicPreviewActive { isMicPreviewActive = false }
            return
        }

        if !isMicPreviewActive {
            isMicPreviewActive = true
            previewTape.reset()
            previewTapeStart = CFAbsoluteTimeGetCurrent()
        }
        micMonitor.start(deviceID: targetID) { [weak self] raw in
            Task { @MainActor [weak self] in
                guard let self, self.isMicPreviewActive else { return }
                let cur = self.micPreviewLevel.value
                self.micPreviewLevel.value = raw >= cur ? raw : max(raw, cur * 0.72)
                self.previewTape.push(raw, lane: .mic, at: CFAbsoluteTimeGetCurrent() - self.previewTapeStart)
            }
        }
    }

    func setMicInputVolume(_ volume: Float) {
        let clamped = min(max(volume, 0), 1)
        lastMicVolumeWriteAt = Date()
        micInputVolume = clamped
        guard let uid = targetPreviewMicID else { return }
        _ = AudioDevices.setInputVolume(clamped, uid: uid)
    }

    private func syncMicVolumeObserver(for uid: String) {
        if let state = AudioDevices.inputVolumeState(uid: uid) {
            if abs(micInputVolume - state.volume) > 0.005 { micInputVolume = state.volume }
            canAdjustMicVolume = state.canSet
        } else {
            micInputVolume = 0
            canAdjustMicVolume = false
        }
        guard observedVolumeMicID != uid || micVolumeObserverRemover == nil else { return }
        clearMicVolumeObserver()
        observedVolumeMicID = uid
        micVolumeObserverRemover = AudioDevices.observeInputVolume(uid: uid) { [weak self] volume in
            Task { @MainActor [weak self] in
                guard let self, self.observedVolumeMicID == uid else { return }
                guard Date().timeIntervalSince(self.lastMicVolumeWriteAt) >= 0.2 else { return }
                if abs(self.micInputVolume - volume) > 0.005 {
                    self.micInputVolume = volume
                }
            }
        }
    }

    private func clearMicVolumeObserver() {
        micVolumeObserverRemover?()
        micVolumeObserverRemover = nil
        observedVolumeMicID = nil
    }

    func stopMicPreviewAndWait() async {
        micPreviewLevel.value = 0
        if isMicPreviewActive { isMicPreviewActive = false }
        await micMonitor.stopAndWait()
    }

    func requestMicPermissionForPreview() {
        Task {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            micPermission = AVCaptureDevice.authorizationStatus(for: .audio)
            updateMicPreview()
        }
    }

    func openMicPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") else { return }
        NSWorkspace.shared.open(url)
    }
}
