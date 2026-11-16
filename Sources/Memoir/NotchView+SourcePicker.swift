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
    // MARK: - Pilih sumber (gaya Discord: Aplikasi / Layar Penuh, kartu bergambar)

    private static let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
    private static let twoColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)

    private func zoomTransition(_ role: PickerZoomRole) -> AnyTransition {
        .modifier(
            active: PickerZoomModifier(role: role, active: true, zoom: sourceZoom, reduceMotion: reduceMotion),
            identity: PickerZoomModifier(role: role, active: false, zoom: sourceZoom, reduceMotion: reduceMotion)
        )
    }

    var sourcePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                pickerTabButton(.apps, title: L10n.appsTab, icon: "macwindow.on.rectangle")
                pickerTabButton(.screens, title: L10n.displaysTab, icon: "display")
                Spacer(minLength: 0)
                Button { model.refreshSources(promptIfNeeded: true) } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11))
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(L10n.refreshListA11y)
                .help(L10n.refreshListHelp)
            }

            Group {
                if model.pickerTab == .screens {
                    screensGrid.transition(Motion.slide(from: .trailing))
                } else if let app = model.openedAppItem, let window = model.openedWindowItem(in: app) {
                    windowDetail(app, window: window).id(window.id).transition(zoomTransition(.windowDetail))
                } else if let app = model.openedAppItem {
                    appDetail(app).id(app.id).transition(zoomTransition(.appDetail))
                } else {
                    appsGrid.transition(sourceZoom.isTabSwitch ? Motion.slide(from: .leading) : zoomTransition(.grid))
                }
            }
            .frame(height: 280)
            .frame(maxWidth: .infinity)
            .surface(9)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .coordinateSpace(name: "pickerStage")
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { sourceZoom.stageSize = geo.size }
                        .onChange(of: geo.size) { _, next in sourceZoom.stageSize = next }
                }
            }

            HStack(spacing: 5) {
                Image(systemName: model.selectionLabel == nil ? "circle.dashed" : "checkmark.circle.fill")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(model.selectionLabel == nil ? 0.4 : 0.9))
                MarqueeText(text: model.selectionLabel ?? L10n.nothingSelected,
                            color: .white.opacity(0.65))
                    .id(model.selectionLabel ?? "")
                    .transition(.opacity)
            }
            .animation(.easeOut(duration: 0.18), value: model.selectionLabel)
        }
    }

    private func pickerTabButton(_ tab: PickerTab, title: String, icon: String) -> some View {
        let active = model.pickerTab == tab
        return Button {
            sourceZoom.isTabSwitch = true
            model.pickerTab = tab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10))
                Text(title).font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(active ? .white : .white.opacity(0.5))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? Color.white.opacity(0.14) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var screensGrid: some View {
        RoundedScrollView {
            LazyVGrid(columns: Self.gridColumns, spacing: 10) {
                ForEach(model.displays) { item in
                    let id = SourceID.display(item.id)
                    sourceCard(selected: model.selectedSource == id, image: model.thumbnail(id),
                               icon: symbol("display"), title: item.name) { _ in
                        model.selectedSource = id
                    }
                }
            }
            .padding(.leading, 8).padding(.vertical, 8).padding(.trailing, 4)
        }
    }

    private var appsGrid: some View {
        RoundedScrollView {
            if model.apps.isEmpty {
                Text(L10n.noAppsFound)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
            }
            LazyVGrid(columns: Self.gridColumns, spacing: 10) {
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
            .padding(.leading, 8).padding(.vertical, 8).padding(.trailing, 4)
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

    // MARK: Isi satu aplikasi: jendela dulu; jika > 1 jendela bertab, klik jendela untuk masuk ke daftar tabnya

    /// Kartu horizontal ringkas (Opsi A): thumbnail mini di kiri, judul (+ subteks opsional) di tengah.
    private func compactSourceRow(selected: Bool, image: NSImage?, icon: AnyView, title: String,
                                  subtitle: String? = nil, thumbSize: CGSize, showCheckmark: Bool,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Color.white.opacity(0.06)
                    if let image {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                            .transition(.opacity)
                    } else {
                        icon.frame(width: 18, height: 18).opacity(0.65)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.25), value: image != nil)
                .frame(width: thumbSize.width, height: thumbSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.white.opacity(selected ? 0.9 : 0.1), lineWidth: selected ? 1.5 : 0.75))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: subtitle == nil ? 11 : 12, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if showCheckmark {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(selected ? 0.95 : 0.3))
                        .padding(.trailing, 2)
                }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 9)
                .fill(selected ? Color.white.opacity(0.14) : Color.white.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 9)
                .strokeBorder(Color.white.opacity(selected ? 0.35 : 0.08), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func detailHeader(backTitle: String, icon: AnyView, title: String,
                              backAction: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Button(action: backAction) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                    Text(backTitle).font(.system(size: 11)).lineLimit(1)
                }
                .foregroundColor(.white.opacity(0.7))
                .padding(.vertical, 4).padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            Spacer(minLength: 12)
            icon.frame(width: 14, height: 14)
            Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)
    }

    private func appDetail(_ app: AppItem) -> some View {
        let multiWindow = app.windows.count > 1
        let partitions = multiWindow ? model.tabPartitions(for: app) : nil
        let directSource = multiWindow ? nil : model.tabSource(for: app)

        return VStack(alignment: .leading, spacing: 0) {
            detailHeader(backTitle: L10n.appsTab, icon: appIcon(app), title: app.name) {
                sourceZoom.isTabSwitch = false
                sourceZoom.detailZoomsPast = false
                model.openedApp = nil
            }

            RoundedScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel(L10n.windowsSectionHeader)
                    let whole = SourceID.app(app.id)
                    if multiWindow {
                        LazyVGrid(columns: Self.gridColumns, spacing: 10) {
                            sourceCard(selected: model.selectedSource == whole, image: model.thumbnail(whole),
                                       icon: appIcon(app), title: L10n.entireAppTitle(app.name)) { _ in
                                model.selectedSource = whole
                            }
                            ForEach(app.windows) { window in
                                let winTabs = partitions?.byWindowID[window.id] ?? []
                                let opens = !winTabs.isEmpty
                                let id = SourceID.window(window.id)
                                let selected = model.selectedSource == id || (opens && partitions.map { p in
                                    winTabs.contains { SourceID.tab(bundleID: p.key, tabID: $0.id) == model.selectedSource }
                                } ?? false)
                                sourceCard(selected: selected, image: model.thumbnail(id),
                                           icon: symbol("macwindow"), title: window.title,
                                           badge: opens ? L10n.tabCountBadge(winTabs.count) : nil,
                                           trackZoom: opens) { anchor in
                                    if opens {
                                        sourceZoom.isTabSwitch = false
                                        sourceZoom.windowAnchor = anchor
                                        sourceZoom.detailZoomsPast = true
                                        model.openedWindow = window.id
                                    } else {
                                        model.selectedSource = id
                                    }
                                }
                            }
                        }
                    } else if let window = app.windows.first {
                        let id = SourceID.window(window.id)
                        LazyVGrid(columns: Self.twoColumns, spacing: 8) {
                            compactSourceRow(selected: model.selectedSource == whole,
                                             image: model.thumbnail(whole),
                                             icon: appIcon(app),
                                             title: L10n.entireAppTitle(app.name),
                                             thumbSize: CGSize(width: 52, height: 34),
                                             showCheckmark: false) {
                                model.selectedSource = whole
                            }
                            compactSourceRow(selected: model.selectedSource == id,
                                             image: model.thumbnail(id),
                                             icon: symbol("macwindow"),
                                             title: window.title,
                                             thumbSize: CGSize(width: 52, height: 34),
                                             showCheckmark: false) {
                                model.selectedSource = id
                            }
                        }
                    } else {
                        compactSourceRow(selected: model.selectedSource == whole,
                                         image: model.thumbnail(whole),
                                         icon: appIcon(app),
                                         title: L10n.entireAppTitle(app.name),
                                         thumbSize: CGSize(width: 78, height: 48),
                                         showCheckmark: true) {
                            model.selectedSource = whole
                        }
                    }

                    if let partitions {
                        if !partitions.unmatchedTabs.isEmpty {
                            tabsSection(partitions.unmatchedTabs, key: partitions.key)
                        } else {
                            Text(L10n.otherProfileHint)
                                .font(.system(size: 10))
                                .foregroundColor(.white.opacity(0.55))
                                .padding(.leading, 4).padding(.top, 2)
                        }
                    } else if let directSource {
                        tabsSection(directSource.tabs, key: directSource.key)
                    } else if Browsers.isChromium(app.bundleID) {
                        connectBox(app)
                    }
                }
                .padding(.leading, 8).padding(.vertical, 8).padding(.trailing, 4)
            }
        }
    }

    private func windowDetail(_ app: AppItem, window: WindowItem) -> some View {
        let partitions = model.tabPartitions(for: app)
        let windowTabs = partitions?.byWindowID[window.id] ?? []

        return VStack(alignment: .leading, spacing: 0) {
            detailHeader(backTitle: app.name, icon: appIcon(app), title: window.title) {
                sourceZoom.isTabSwitch = false
                sourceZoom.detailZoomsPast = true
                model.openedWindow = nil
            }

            RoundedScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel(L10n.singleWindowHeader)
                    let id = SourceID.window(window.id)
                    compactSourceRow(selected: model.selectedSource == id,
                                     image: model.thumbnail(id),
                                     icon: symbol("macwindow"),
                                     title: L10n.recordWholeWindowTitle,
                                     subtitle: L10n.recordWholeWindowSubtitle,
                                     thumbSize: CGSize(width: 78, height: 48),
                                     showCheckmark: true) {
                        model.selectedSource = id
                    }

                    if let partitions, !windowTabs.isEmpty {
                        tabsSection(windowTabs, key: partitions.key, showProfileHint: false)
                    } else if Browsers.isChromium(app.bundleID), model.tabSource(for: app) == nil {
                        connectBox(app)
                    }
                }
                .padding(.leading, 8).padding(.vertical, 8).padding(.trailing, 4)
            }
        }
    }

    private func tabsSection(_ tabs: [BrowserTab], key: String, showProfileHint: Bool = true) -> some View {
        let windowIDs = tabs.map(\.windowID).reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }
        return VStack(alignment: .leading, spacing: 4) {
            sectionLabel(L10n.tabsSectionHeader(tabs.count))
            ForEach(Array(windowIDs.enumerated()), id: \.element) { index, windowID in
                let inWindow = tabs.filter { $0.windowID == windowID }
                if windowIDs.count > 1 {
                    Text(L10n.windowGroupHeader(index + 1, tabs: inWindow.count))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.white.opacity(0.4))
                        .padding(.leading, 4).padding(.top, index == 0 ? 0 : 4)
                }
                ForEach(inWindow) { tab in tabRow(tab, bundleID: key) }
            }
            if showProfileHint {
                Text(L10n.otherProfileHint)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.55))
                    .padding(.leading, 4).padding(.top, 2)
            }
        }
    }

    private func tabRow(_ tab: BrowserTab, bundleID: String) -> some View {
        let id = SourceID.tab(bundleID: bundleID, tabID: tab.id)
        let selected = model.selectedSource == id
        return Button { model.selectedSource = id } label: {
            HStack(spacing: 8) {
                favicon(tab).frame(width: 14, height: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tab.title).font(.system(size: 12)).lineLimit(1)
                    Text(tab.host).font(.system(size: 10)).foregroundColor(.white.opacity(0.45)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if tab.audible {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 9)).foregroundColor(.white.opacity(0.6))
                }
                if tab.active {
                    Text(L10n.activeBadge)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.white.opacity(0.6))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                }
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(selected ? 0.95 : 0.3))
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7)
                .fill(selected ? Color.white.opacity(0.14) : Color.white.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 7)
                .strokeBorder(Color.white.opacity(selected ? 0.35 : 0), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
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

    /// Kartu bergambar: thumbnail live di atas, ikon + nama di bawah.
    private func sourceCard(selected: Bool, image: NSImage?, icon: AnyView, title: String,
                            badge: String? = nil, trackZoom: Bool = false,
                            action: @escaping (UnitPoint) -> Void) -> some View {
        ZoomCardButton(zoom: sourceZoom, trackFrame: trackZoom, action: action) {
            VStack(alignment: .leading, spacing: 5) {
                ZStack(alignment: .bottomTrailing) {
                    ZStack {
                        Color.white.opacity(0.06)
                        if let image {
                            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                                .transition(.opacity)
                        } else {
                            icon.frame(width: 28, height: 28).opacity(0.6)
                                .transition(.opacity)
                        }
                    }
                    .animation(.easeOut(duration: 0.25), value: image != nil)
                    .frame(maxWidth: .infinity)
                    .frame(height: 100)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(Color.white.opacity(selected ? 0.9 : 0.08), lineWidth: selected ? 2 : 1))
                    .scaleEffect(selected ? 1 : 0.985)
                    .animation(.spring(response: 0.25, dampingFraction: 0.8), value: selected)

                    if let badge {
                        HStack(spacing: 2) {
                            Text(badge)
                            Image(systemName: "chevron.right")
                        }
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.75)))
                        .padding(5)
                    }
                }
                HStack(spacing: 5) {
                    icon.frame(width: 14, height: 14)
                    Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Browser belum tersambung: penjelasan + tombol Hubungkan.
    private func connectBox(_ app: AppItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.connectPrompt(app.name))
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.bridgeInfo, id: \.self) { line in
                    Text(line)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.white.opacity(0.45))
                        .lineLimit(1)
                }
            }
            Button { model.reconnectBridge() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "link").font(.system(size: 10, weight: .semibold))
                    Text(L10n.connectButton).font(.system(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.18)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(7, fill: 0.06)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .sectionHeaderStyle()
            .padding(.horizontal, 4)
            .padding(.top, 2)
    }

    private func symbol(_ name: String) -> AnyView {
        AnyView(Image(systemName: name)
            .font(.system(size: 11))
            .foregroundColor(.white.opacity(0.75)))
    }

    private func appIcon(_ app: AppItem) -> AnyView {
        guard let icon = app.icon else { return symbol("app") }
        return AnyView(Image(nsImage: icon).resizable().interpolation(.high))
    }
}
