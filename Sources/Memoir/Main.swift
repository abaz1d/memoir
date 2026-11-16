import AppKit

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
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        notch = NotchController(model: model)
        setupStatusItem()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.phase != .idle else { return .terminateNow }
        // Selesaikan dan simpan rekaman dulu sebelum keluar.
        model.stop { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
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
        menu.addItem(withTitle: "Buka / Tutup Panel", action: #selector(togglePanel), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Buka Folder Rekaman", action: #selector(openFolder), keyEquivalent: "o").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Keluar dari Memoir", action: #selector(quit), keyEquivalent: "q").target = self
        item.menu = menu
        statusItem = item
    }

    @objc private func togglePanel() { notch?.toggleExpanded() }
    @objc private func openFolder() { model.openFolder() }
    @objc private func quit() { NSApp.terminate(nil) }
}
