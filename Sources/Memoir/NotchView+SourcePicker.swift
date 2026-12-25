import SwiftUI

final class SourceZoomState {
    var stageSize: CGSize = CGSize(width: 360, height: 280)
    var appAnchor: UnitPoint = .center
    var windowAnchor: UnitPoint = .center
    var detailZoomsPast = false
    var isTabSwitch = false
}

private enum PickerZoomRole { case grid, appDetail, windowDetail }

private struct PickerZoomModifier: ViewModifier {
    let role: PickerZoomRole
    let active: Bool
    let zoom: SourceZoomState
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let scale: CGFloat
        let anchor: UnitPoint
        if !active || reduceMotion || zoom.isTabSwitch {
            scale = 1
            anchor = .center
        } else {
            switch role {
            case .grid:
                scale = 1.18
                anchor = zoom.appAnchor
            case .appDetail:
                if zoom.detailZoomsPast {
                    scale = 1.18
                    anchor = zoom.windowAnchor
                } else {
                    scale = 0.72
                    anchor = zoom.appAnchor
                }
            case .windowDetail:
                scale = 0.72
                anchor = zoom.windowAnchor
            }
        }
        return content
            .scaleEffect(scale, anchor: anchor)
            .opacity(active ? 0 : 1)
    }
}

private struct ZoomCardButton<Label: View>: View {
    let zoom: SourceZoomState
    let trackFrame: Bool
    let action: (UnitPoint) -> Void
    @ViewBuilder let label: () -> Label
    @State private var rect: CGRect = .zero

    var body: some View {
        Button {
            let size = zoom.stageSize
            let anchor: UnitPoint
            if trackFrame, size.width > 1, size.height > 1, !rect.isEmpty {
                anchor = UnitPoint(
                    x: min(max(rect.midX / size.width, 0.08), 0.92),
                    y: min(max(rect.midY / size.height, 0.08), 0.92)
                )
            } else {
                anchor = .center
            }
            action(anchor)
        } label: {
            label()
        }
        .background {
            if trackFrame {
                GeometryReader { geo in
                    let frame = geo.frame(in: .named("pickerStage"))
                    Color.clear
                        .onAppear { rect = frame }
                        .onChange(of: frame) { _, next in rect = next }
                }
            }
        }
    }
}

extension NotchView {
    // MARK: - Pilih sumber (kartu bergambar; browser dibuka menjadi jendela + tab)

    private static let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    private func zoomTransition(_ role: PickerZoomRole) -> AnyTransition {
        .modifier(
            active: PickerZoomModifier(role: role, active: true, zoom: sourceZoom, reduceMotion: reduceMotion),
            identity: PickerZoomModifier(role: role, active: false, zoom: sourceZoom, reduceMotion: reduceMotion)
        )
    }

    var sourcePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if model.pickerTab == .apps, let app = model.openedAppItem {
                    backPill(app)
                } else {
                    CapsuleSegment(options: [PickerTab.apps, .screens],
                                   selection: Binding(get: { model.pickerTab }, set: {
                                       sourceZoom.isTabSwitch = true
                                       model.pickerTab = $0
                                   }), height: 34) { $0 == .apps ? L10n.appsTab : L10n.displaysTab }
                }
                Spacer(minLength: 0)
                RoundIconButton(icon: "arrow.clockwise", label: L10n.refreshListHelp) {
                    model.refreshSources(promptIfNeeded: true)
                }
            }

            Group {
                if model.pickerTab == .screens {
                    screensGrid.transition(Motion.slide(from: .trailing))
                } else if let app = model.openedAppItem {
                    Group {
                        if isBrowser(app) { browserDetail(app) } else { appDetail(app) }
                    }
                    .id(app.id)
                    .transition(zoomTransition(.appDetail))
                } else {
                    appsGrid.transition(sourceZoom.isTabSwitch ? Motion.slide(from: .leading) : zoomTransition(.grid))
                }
            }
            .frame(height: 264)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .coordinateSpace(name: "pickerStage")
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { sourceZoom.stageSize = geo.size }
                        .onChange(of: geo.size) { _, next in sourceZoom.stageSize = next }
                }
            }
        }
    }

    private func isBrowser(_ app: AppItem) -> Bool {
        Browsers.isChromium(app.bundleID) || model.tabSource(for: app) != nil
    }

    private func backPill(_ app: AppItem) -> some View {
        Button {
            sourceZoom.isTabSwitch = false
            model.openedApp = nil
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                appIcon(app).frame(width: 16, height: 16)
                Text(app.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            .padding(.leading, 11).padding(.trailing, 15)
            .frame(height: 34)
            .background(Capsule().fill(Color.white.opacity(0.085)))
            .contentShape(Capsule())
        }
        .buttonStyle(.notch)
        .accessibilityLabel(L10n.backTitle)
        .tip(L10n.backTitle)
    }

    private var screensGrid: some View {
        RoundedScrollView {
            LazyVGrid(columns: Self.gridColumns, spacing: 8) {
                ForEach(model.displays) { item in
                    let id = SourceID.display(item.id)
                    sourceCard(selected: model.selectedSource == id, image: model.thumbnail(id),
                               icon: symbol("display"), title: item.name) { _ in
                        model.selectedSource = id
                    }
                }
            }
        }
    }

    private var appsGrid: some View {
        RoundedScrollView {
            if model.apps.isEmpty {
                Text(L10n.noAppsFound)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.62))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 100)
            }
            LazyVGrid(columns: Self.gridColumns, spacing: 8) {
                ForEach(model.apps) { app in
                    let id = SourceID.app(app.id)
                    let opens = model.hasChildren(app)
                    // Aplikasi dengan beberapa jendela / tab dibuka dulu; selain itu langsung dipilih.
                    sourceCard(selected: model.selectedSource.map { belongs($0, to: app) } ?? false,
                               image: model.thumbnail(id), icon: appIcon(app), title: app.name,
                               badge: opens ? appBadge(app) : nil, trackZoom: opens) { anchor in
                        if opens {
                            sourceZoom.isTabSwitch = false
                            sourceZoom.appAnchor = anchor
                            sourceZoom.detailZoomsPast = false
                            model.openedApp = app.id
                        } else {
                            model.selectedSource = id
                        }
                    }
                }
            }
        }
    }

    private func appBadge(_ app: AppItem) -> String {
        if app.windows.count > 1 { return L10n.windowCountBadge(app.windows.count) }
        if let source = model.tabSource(for: app) { return L10n.tabCountBadge(source.tabs.count) }
        return L10n.openBadge
    }

    /// Apakah sumber yang dipilih ada di dalam aplikasi ini (aplikasinya, jendelanya, atau tabnya).
    private func belongs(_ source: SourceID, to app: AppItem) -> Bool {
        switch source {
        case .app(let pid): return pid == app.id
        case .window(let wid): return app.windows.contains { $0.id == wid }
        case .tab(let bundle, _): return bundle == (model.tabSource(for: app)?.key ?? app.bundleID)
        case .display: return false
        }
    }

    // MARK: Isi satu aplikasi

    /// Aplikasi biasa dengan beberapa jendela: seluruh aplikasi, atau salah satu jendelanya.
    private func appDetail(_ app: AppItem) -> some View {
        RoundedScrollView {
            LazyVGrid(columns: Self.gridColumns, spacing: 8) {
                let whole = SourceID.app(app.id)
                sourceCard(selected: model.selectedSource == whole, image: model.thumbnail(whole),
                           icon: appIcon(app), title: L10n.entireAppTitle(app.name)) { _ in
                    model.selectedSource = whole
                }
                ForEach(app.windows) { window in
                    let id = SourceID.window(window.id)
                    sourceCard(selected: model.selectedSource == id, image: model.thumbnail(id),
                               icon: symbol("macwindow"), title: window.title) { _ in
                        model.selectedSource = id
                    }
                }
            }
        }
    }

    /// Browser: jendela di kiri, tab milik jendela itu di kanan.
    private func browserDetail(_ app: AppItem) -> some View {
        let partitions = model.tabPartitions(for: app)
        let tabs: (WindowItem) -> [BrowserTab] = { partitions?.byWindowID[$0.id] ?? [] }
        let current = model.openedWindowItem(in: app)
            ?? app.windows.first { !tabs($0).isEmpty }
            ?? app.windows.first

        return HStack(alignment: .top, spacing: 8) {
            RoundedScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(app.windows) { window in
                        let count = tabs(window).count
                        sourceCard(selected: window.id == current?.id, image: model.thumbnail(.window(window.id)),
                                   icon: symbol("macwindow"), title: window.title,
                                   badge: count > 0 ? L10n.tabCountBadge(count) : nil) { _ in
                            model.openedWindow = window.id
                        }
                    }
                }
            }
            .frame(width: 204)

            RoundedScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    // Pilihan "semua" di atas, supaya tidak tenggelam di bawah daftar tab yang panjang.
                    let whole = SourceID.app(app.id)
                    choiceRow(selected: model.selectedSource == whole, icon: appIcon(app),
                              title: L10n.entireAppTitle(app.name), subtitle: nil) {
                        model.selectedSource = whole
                    }
                    if let current {
                        let id = SourceID.window(current.id)
                        choiceRow(selected: model.selectedSource == id, icon: symbol("macwindow"),
                                  title: L10n.recordWholeWindowTitle, subtitle: L10n.recordWholeWindowSubtitle) {
                            model.selectedSource = id
                        }
                    }
                    if let partitions {
                        Color.clear.frame(height: 3)
                        let own = current.map(tabs) ?? []
                        // Jendela yang tabnya tidak bisa dipasangkan: tampilkan tab yang tersisa supaya tetap bisa dipilih.
                        ForEach(own.isEmpty ? partitions.unmatchedTabs : own) { tab in
                            tabRow(tab, bundleID: partitions.key)
                        }
                    }
                    if partitions == nil {
                        connectBox(app)
                    } else {
                        Text(L10n.otherProfileHint)
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.62))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 6).padding(.top, 4)
                    }
                }
            }
        }
    }

    private func tabRow(_ tab: BrowserTab, bundleID: String) -> some View {
        let id = SourceID.tab(bundleID: bundleID, tabID: tab.id)
        return choiceRow(selected: model.selectedSource == id, icon: AnyView(favicon(tab)), title: tab.title,
                         subtitle: tab.host, badge: tab.active ? L10n.activeBadge : nil, audible: tab.audible) {
            model.selectedSource = id
        }
    }

    private func choiceRow(selected: Bool, icon: AnyView, title: String, subtitle: String?, badge: String? = nil,
                           audible: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon.frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if let subtitle {
                        Text(subtitle).font(.system(size: 11)).opacity(0.68).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if audible { Image(systemName: "speaker.wave.2.fill").font(.system(size: 10)).opacity(0.7) }
                if let badge { Text(badge).font(.system(size: 10, weight: .semibold)).opacity(0.7) }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 48)
            .choiceCard(selected: selected, radius: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .tip(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func favicon(_ tab: BrowserTab) -> some View {
        if let url = tab.favIconURL {
            AsyncImage(url: url) { image in
                image.resizable().interpolation(.high)
            } placeholder: {
                symbol("globe")
            }
        } else {
            symbol("globe")
        }
    }

    /// Kartu bergambar: thumbnail live di atas, ikon + nama di bawah. Terpilih = kartu putih.
    private func sourceCard(selected: Bool, image: NSImage?, icon: AnyView, title: String,
                            badge: String? = nil, trackZoom: Bool = false,
                            action: @escaping (UnitPoint) -> Void) -> some View {
        ZoomCardButton(zoom: sourceZoom, trackFrame: trackZoom, action: action) {
            VStack(spacing: 0) {
                ZStack {
                    Color.black.opacity(selected ? 0.82 : 0.35)
                    if let image {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                            .transition(.opacity)
                    } else {
                        icon.frame(width: 28, height: 28).opacity(0.7)
                            .foregroundColor(.white)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.25), value: image != nil)
                .frame(maxWidth: .infinity)
                .frame(height: 90)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                HStack(spacing: 6) {
                    icon.frame(width: 14, height: 14)
                    Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if let badge { Text(badge).font(.system(size: 11)).opacity(0.68).fixedSize() }
                }
                .padding(.horizontal, 7)
                .frame(height: 32)
            }
            .padding(.top, 6).padding(.horizontal, 6)
            .choiceCard(selected: selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .tip(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Browser belum tersambung: penjelasan + tombol Hubungkan.
    private func connectBox(_ app: AppItem) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(L10n.connectPrompt(app.name))
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.bridgeInfo, id: \.self) { line in
                    Text(line)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
            PanelPill(title: L10n.connectButton, icon: "link", height: 32) { model.reconnectBridge() }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .choiceCard(selected: false, radius: 16)
    }

    /// Ikon SF Symbol yang mengikuti warna teks kartunya (putih, atau hitam saat terpilih).
    private func symbol(_ name: String) -> AnyView {
        AnyView(Image(systemName: name).font(.system(size: 12)).opacity(0.8))
    }

    private func appIcon(_ app: AppItem) -> AnyView {
        guard let icon = app.icon else { return symbol("app") }
        return AnyView(Image(nsImage: icon).resizable().interpolation(.high))
    }
}
