import Cocoa

/// L'icône dans la barre des menus et son menu.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let mouseItem = NSMenuItem(title: "Inverser la souris (molette)",
                                       action: #selector(toggleMouse), keyEquivalent: "")
    private let trackpadItem = NSMenuItem(title: "Inverser le trackpad",
                                          action: #selector(toggleTrackpad), keyEquivalent: "")
    private let horizontalItem = NSMenuItem(title: "Inverser aussi le défilement horizontal",
                                            action: #selector(toggleHorizontal), keyEquivalent: "")
    private var retryTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "arrow.up.arrow.down",
                                accessibilityDescription: "ScrollFlip")
            image?.isTemplate = true
            button.image = image
        }

        let menu = NSMenu()
        let title = NSMenuItem(title: "ScrollFlip", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())

        for item in [mouseItem, trackpadItem, horizontalItem] {
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Ouvrir les réglages Accessibilité…",
                                  action: #selector(openAccessibilitySettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(NSMenuItem(title: "Quitter ScrollFlip",
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu

        // Demande l'autorisation (macOS affiche sa fenêtre la 1re fois),
        // puis réessaie toutes les 2 s tant qu'elle n'est pas accordée.
        _ = ScrollInverter.hasPermission(prompt: true)
        tryStart()
        if !ScrollInverter.isRunning {
            retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                self?.tryStart()
            }
        }
        refreshMenu()
    }

    private func tryStart() {
        if ScrollInverter.hasPermission(prompt: false), ScrollInverter.start() {
            retryTimer?.invalidate()
            retryTimer = nil
        }
        refreshMenu()
    }

    private func refreshMenu() {
        statusLine.title = ScrollInverter.isRunning
            ? "✅ Actif"
            : "⚠️ En attente de l'autorisation Accessibilité"
        mouseItem.state = Prefs.invertMouse ? .on : .off
        trackpadItem.state = Prefs.invertTrackpad ? .on : .off
        horizontalItem.state = Prefs.invertHorizontal ? .on : .off
    }

    @objc private func toggleMouse() { Prefs.invertMouse.toggle(); refreshMenu() }
    @objc private func toggleTrackpad() { Prefs.invertTrackpad.toggle(); refreshMenu() }
    @objc private func toggleHorizontal() { Prefs.invertHorizontal.toggle(); refreshMenu() }

    @objc private func openAccessibilitySettings() {
        let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}
