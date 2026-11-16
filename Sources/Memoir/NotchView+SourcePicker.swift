import SwiftUI

extension NotchView {
    // MARK: - Pilih sumber (gaya Discord: Aplikasi / Layar Penuh, kartu bergambar)

    private static let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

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
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.refreshListA11y)
                .help(L10n.refreshListHelp)
            }

            Group {
                if model.pickerTab == .screens {
                    screensGrid.transition(Motion.slide(from: .trailing))
                } else if let app = model.openedAppItem {
                    appDetail(app).id(app.id).transition(Motion.slide(from: .trailing))
                } else {
                    appsGrid.transition(Motion.slide(from: .leading))
                }
            }
            .frame(height: 280)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.05)))
            .clipShape(RoundedRectangle(cornerRadius: 9))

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
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var screensGrid: some View {
        RoundedScrollView {
            LazyVGrid(columns: Self.gridColumns, spacing: 10) {
                ForEach(model.displays) { item in
                    let id = SourceID.display(item.id)
                    sourceCard(selected: model.selectedSource == id, image: model.thumbnail(id),
                               icon: symbol("display"), title: item.name) {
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
                               badge: opens ? appBadge(app) : nil) {
                        if opens { model.openedApp = app.id } else { model.selectedSource = id }
                    }
                }
            }
            .padding(.leading, 8).padding(.vertical, 8).padding(.trailing, 4)
        }
    }

    private func appBadge(_ app: AppItem) -> String {
        if let source = model.tabSource(for: app) { return L10n.tabCountBadge(source.tabs.count) }
        if app.windows.count > 1 { return L10n.windowCountBadge(app.windows.count) }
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

    // MARK: Isi satu aplikasi: seluruh aplikasi, jendela-jendelanya, dan tab (browser)

    private func appDetail(_ app: AppItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button { model.openedApp = nil } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        Text(L10n.appsTab).font(.system(size: 11))
                    }
                    .foregroundColor(.white.opacity(0.7))
                    .padding(.vertical, 4).padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 12)
                appIcon(app).frame(width: 14, height: 14)
                Text(app.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)

            RoundedScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let source = model.tabSource(for: app) {
                        tabsSection(source.tabs, key: source.key)
                    } else if Browsers.isChromium(app.bundleID) {
                        connectBox(app)
                    }

                    sectionLabel(L10n.windowsSectionHeader)
                    LazyVGrid(columns: Self.gridColumns, spacing: 10) {
                        let whole = SourceID.app(app.id)
                        sourceCard(selected: model.selectedSource == whole, image: model.thumbnail(whole),
                                   icon: appIcon(app), title: L10n.entireAppTitle(app.name)) {
                            model.selectedSource = whole
                        }
                        ForEach(app.windows) { window in
                            let id = SourceID.window(window.id)
                            sourceCard(selected: model.selectedSource == id, image: model.thumbnail(id),
                                       icon: symbol("macwindow"), title: window.title) {
                                model.selectedSource = id
                            }
                        }
                    }
                }
                .padding(.leading, 8).padding(.vertical, 8).padding(.trailing, 4)
            }
        }
    }

    private func tabsSection(_ tabs: [BrowserTab], key: String) -> some View {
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
            Text(L10n.otherProfileHint)
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.55))
                .padding(.leading, 4).padding(.top, 2)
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
        .buttonStyle(.plain)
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
                            badge: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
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
        .buttonStyle(.plain)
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
            .buttonStyle(.plain)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.06)))
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .semibold))
            .foregroundColor(.white.opacity(0.4))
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
