import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let watcher = ScreenshotWatcher()
    private var statusItem: NSStatusItem?
    private var statusMenuItem = NSMenuItem(title: "Starting...", action: nil, keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureStatusMenu()

        watcher.statusHandler = { [weak self] message in
            self?.statusMenuItem.title = message
        }
        watcher.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        watcher.stop()
    }

    private func configureStatusMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            if let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "SnapName") {
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "SN"
            }
        }

        statusMenuItem.isEnabled = false

        let menu = NSMenu()
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Open Screenshots Folder", action: #selector(openScreenshotsFolder), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Log", action: #selector(openLog), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit SnapName", action: #selector(quit), keyEquivalent: "q"))

        item.menu = menu
        statusItem = item
    }

    @objc private func openScreenshotsFolder() {
        NSWorkspace.shared.open(watcher.directoryURL)
    }

    @objc private func openLog() {
        NSWorkspace.shared.open(SnapNameLog.logURL)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
