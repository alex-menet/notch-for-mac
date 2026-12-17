import Cocoa
import ServiceManagement

/// The menu bar icon and its menu.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let mouseItem = NSMenuItem(title: "Reverse mouse (wheel)",
                                       action: #selector(toggleMouse), keyEquivalent: "")
    private let trackpadItem = NSMenuItem(title: "Reverse trackpad",
                                          action: #selector(toggleTrackpad), keyEquivalent: "")
    private let horizontalItem = NSMenuItem(title: "Also reverse horizontal scrolling",
                                            action: #selector(toggleHorizontal), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Launch at login",
                                       action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
    private var retryTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "arrow.up.arrow.down",
                                accessibilityDescription: "Scroll for Mac")
            image?.isTemplate = true
            button.image = image
        }

        let menu = NSMenu()
        let title = NSMenuItem(title: "Scroll for Mac", action: nil, keyEquivalent: "")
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
        loginItem.target = self
        menu.addItem(loginItem)
        let settings = NSMenuItem(title: "Open Accessibility Settings…",
                                  action: #selector(openAccessibilitySettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(NSMenuItem(title: "Quit Scroll for Mac",
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu

        enableLaunchAtLoginOnFirstRun()

        // Ask for permission (macOS shows its prompt the first time),
        // then retry every 2 s until it is granted.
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
            ? "✅ Active"
            : "⚠️ Waiting for Accessibility permission"
        mouseItem.state = Prefs.invertMouse ? .on : .off
        trackpadItem.state = Prefs.invertTrackpad ? .on : .off
        horizontalItem.state = Prefs.invertHorizontal ? .on : .off

        if #available(macOS 13.0, *) {
            loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        } else {
            loginItem.isHidden = true // macOS 12: set it up manually (see README)
        }
    }

    // MARK: - Launch at login

    /// On the very first launch, the app adds itself to the macOS
    /// Login Items. After that, you decide from the menu.
    private func enableLaunchAtLoginOnFirstRun() {
        guard #available(macOS 13.0, *) else { return }
        let key = "didSetUpLaunchAtLogin"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        try? SMAppService.mainApp.register()
    }

    @objc private func toggleLaunchAtLogin() {
        guard #available(macOS 13.0, *) else { return }
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            // If macOS needs manual approval, open the right settings pane.
            SMAppService.openSystemSettingsLoginItems()
        }
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        refreshMenu()
    }

    // MARK: - Menu actions

    @objc private func toggleMouse() { Prefs.invertMouse.toggle(); refreshMenu() }
    @objc private func toggleTrackpad() { Prefs.invertTrackpad.toggle(); refreshMenu() }
    @objc private func toggleHorizontal() { Prefs.invertHorizontal.toggle(); refreshMenu() }

    @objc private func openAccessibilitySettings() {
        let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}
