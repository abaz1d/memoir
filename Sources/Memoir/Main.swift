import AppKit
import Combine

@main
enum MemoirMain {
    @MainActor static func main() {
        // Dijalankan Chrome sebagai native messaging host: cukup jadi relay, tanpa UI.
        if Relay.isRelayInvocation(CommandLine.arguments) { Relay.run() }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = RecorderModel()
    private var notch: NotchController?
    private var setupWizard: SetupWizardController?
    private var settingsWindow: SettingsWindowController?
    private var statusItem: NSStatusItem?
    private var togglePanelItem: NSMenuItem?
    private var openFolderItem: NSMenuItem?
    private var settingsItem: NSMenuItem?
    private var setupWizardItem: NSMenuItem?
    private var quitItem: NSMenuItem?
    private var menuBarSub: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        BackgroundCursor.enable()
        model.recoverInterruptedRecordings()
        notch = NotchController(model: model)
        syncStatusItem(show: model.showMenuBarIcon)
        menuBarSub = model.$showMenuBarIcon
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] show in
                Task { @MainActor in self?.syncStatusItem(show: show) }
            }
        NotificationCenter.default.addObserver(forName: .memoirLanguageChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateMenuTitles() }
        }
        NotificationCenter.default.addObserver(forName: .memoirOpenSetupWizard, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.openSetupWizard() }
        }
        NotificationCenter.default.addObserver(forName: .memoirOpenSettings, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.openSettings() }
        }
        if !Prefs.bool(SetupWizardController.completedKey) {
            openSetupWizard()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.phase != .idle else { return .terminateNow }
        // Selesaikan dan simpan rekaman dulu sebelum keluar.
        model.stop { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    private func syncStatusItem(show: Bool) {
        if show {
            if statusItem == nil { setupStatusItem() }
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            togglePanelItem = nil
            openFolderItem = nil
            settingsItem = nil
            setupWizardItem = nil
            quitItem = nil
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let url = Bundle.main.url(forResource: "StatusIcon", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true   // hitam-transparan: macOS mewarnai otomatis (terang/gelap)
            image.accessibilityDescription = "Memoir"
            item.button?.image = image
        } else {
            item.button?.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "Memoir")
        }
        let menu = NSMenu()
        let toggle = menu.addItem(withTitle: L10n.menuTogglePanel, action: #selector(togglePanel), keyEquivalent: "")
        toggle.target = self
        let folder = menu.addItem(withTitle: L10n.menuOpenFolder, action: #selector(openFolder), keyEquivalent: "o")
        folder.target = self
        let settings = menu.addItem(withTitle: L10n.menuSettings, action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        let setup = menu.addItem(withTitle: L10n.menuSetupWizard, action: #selector(openSetupWizard), keyEquivalent: "")
        setup.target = self
        menu.addItem(.separator())
        let quitItem = menu.addItem(withTitle: L10n.menuQuit, action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        self.togglePanelItem = toggle
        self.openFolderItem = folder
        self.settingsItem = settings
        self.setupWizardItem = setup
        self.quitItem = quitItem
        item.menu = menu
        statusItem = item
    }

    private func updateMenuTitles() {
        togglePanelItem?.title = L10n.menuTogglePanel
        openFolderItem?.title = L10n.menuOpenFolder
        settingsItem?.title = L10n.menuSettings
        setupWizardItem?.title = L10n.menuSetupWizard
        quitItem?.title = L10n.menuQuit
    }

    @objc private func togglePanel() { notch?.toggleExpanded() }
    @objc private func openFolder() { model.openFolder() }
    @objc private func openSetupWizard() {
        if setupWizard == nil { setupWizard = SetupWizardController(model: model) }
        setupWizard?.show()
    }
    @objc private func openSettings() {
        if settingsWindow == nil { settingsWindow = SettingsWindowController(model: model) }
        settingsWindow?.show()
    }
    @objc private func quit() { QuitController.shared.ask(model) }
}
