import Cocoa
import SwiftUI
import ServiceManagement

/// Starts everything: the notch, the monitors (music, volume…), the event tap,
/// the window features and the menu bar icon.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private(set) static weak var shared: AppDelegate?

    private var statusItem: NSStatusItem!
    private var notch: NotchWindowController!
    private var settingsWindow: NSWindow?
    private var retryTimer: Timer?
    private var defaultsObserver: NSObjectProtocol?

    /// Features that can be switched on and off right from the menu bar.
    private let menuToggles: [(title: String, key: String)] = [
        ("Music & video", Keys.showMusicActivity),
        ("Volume overlay", Keys.showVolumeHUD),
        ("AI tracking", Keys.aiEnabled),
        ("Weather", Keys.weatherEnabled),
        ("Calendar", Keys.calendarEnabled),
        ("CPU, memory & temperature", Keys.statsEnabled),
        ("Notifications in the notch", Keys.notificationsEnabled),
        ("Cmd+Tab with previews", Keys.switcherEnabled),
        ("Dock previews", Keys.dockPreviewsEnabled),
        ("Reverse scrolling", Keys.scrollEnabled),
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        Keys.registerDefaults()
        let safeMode = detectCrashLoop()

        // Accessibility calls to a frozen app wait 6 s by default: cap them at 0.5 s.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)

        setUpStatusItem()
        notch = NotchWindowController()

        MediaMonitor.shared.start()
        VolumeMonitor.shared.start()
        BatteryMonitor.shared.start()
        BadgeMonitor.shared.start()
        AIMonitor.shared.start()
        DockPreview.shared.start()
        CalendarMonitor.shared.start()
        SystemStats.shared.start()
        WeatherMonitor.shared.start()
        MessagesMonitor.shared.refresh()
        Updater.shared.start()

        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
                MessagesMonitor.shared.refresh()
                TapState.shared.reloadConfig()
            }

        enableLaunchAtLoginOnFirstRun()

        // Accessibility permission: scrolling, volume keys, Cmd+Tab, Dock badges and previews.
        // macOS shows its prompt the first time; then we retry every 2 seconds.
        _ = EventTap.hasPermission(prompt: true)
        tryStartEventTap()
        if safeMode { EventTap.pause(reason: .safeMode) }
        if !EventTap.isRunning {
            retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                self?.tryStartEventTap()
            }
        }

        // Tell the user if the last run crashed (the report is in Settings → General).
        if CrashReporter.pendingReport() != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                NotchModel.shared.show(.toast(Toast(icon: nil, title: "Notch for Mac quit unexpectedly",
                                                    body: "Click to see the report in Settings → General.",
                                                    action: { AppDelegate.shared?.openSettings() })),
                                       seconds: 8)
            }
        }

        // On the very first launch, open the settings to get acquainted.
        if !UserDefaults.standard.bool(forKey: Keys.didFirstLaunch) {
            UserDefaults.standard.set(true, forKey: Keys.didFirstLaunch)
            openSettings()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        EventTap.stop()
        UserDefaults.standard.set(true, forKey: Keys.cleanExit)
        SystemStats.shared.saveNow()
    }

    /// Crash-loop protection. If the app quit unexpectedly twice in a row within
    /// 2 minutes of starting, it starts with the input features paused.
    private func detectCrashLoop() -> Bool {
        let d = UserDefaults.standard
        let crashedLastTime = !d.bool(forKey: Keys.cleanExit) && d.object(forKey: Keys.cleanExit) != nil
        let count = crashedLastTime ? d.integer(forKey: Keys.quickCrashCount) + 1 : 0
        d.set(count, forKey: Keys.quickCrashCount)
        d.set(false, forKey: Keys.cleanExit)
        // Running for 2 minutes = healthy: reset the counter.
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) {
            d.set(0, forKey: Keys.quickCrashCount)
        }
        return count >= 2
    }

    private func tryStartEventTap() {
        if EventTap.hasPermission(prompt: false), EventTap.start() {
            retryTimer?.invalidate()
            retryTimer = nil
        }
    }

    // MARK: - Menu bar icon

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled",
                                accessibilityDescription: "Notch for Mac")
            image?.isTemplate = true
            button.image = image
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    /// Rebuilt each time the menu opens, so the checkmarks are always up to date.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let title = NSMenuItem(title: "Notch for Mac", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        if !EventTap.isRunning {
            let warning = NSMenuItem(title: "⚠️ Waiting for the Accessibility permission",
                                     action: #selector(openAccessibilitySettings), keyEquivalent: "")
            warning.target = self
            menu.addItem(warning)
        }
        if EventTap.isPaused {
            let resume = NSMenuItem(title: "▶️ Resume scrolling, Cmd+Tab and volume keys",
                                    action: #selector(resumeInput), keyEquivalent: "")
            resume.target = self
            menu.addItem(resume)
        }
        if Updater.shared.state == .available {
            let update = NSMenuItem(title: "⬆️ Update available: install now",
                                    action: #selector(installUpdate), keyEquivalent: "")
            update.target = self
            menu.addItem(update)
        } else if Updater.shared.state == .installing {
            let updating = NSMenuItem(title: "Updating… \(Updater.shared.progress)", action: nil, keyEquivalent: "")
            updating.isEnabled = false
            menu.addItem(updating)
        }
        menu.addItem(.separator())

        for toggle in menuToggles {
            let item = NSMenuItem(title: toggle.title, action: #selector(toggleSetting(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = toggle.key
            item.state = UserDefaults.standard.bool(forKey: toggle.key) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        if EventTap.isRunning && !EventTap.isPaused {
            let pause = NSMenuItem(title: "Pause scrolling, Cmd+Tab and volume keys",
                                   action: #selector(pauseInput), keyEquivalent: "")
            pause.target = self
            menu.addItem(pause)
        }
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let check = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        check.target = self
        check.isEnabled = Updater.shared.state != .installing
        menu.addItem(check)
        menu.addItem(NSMenuItem(title: "Quit Notch for Mac",
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func toggleSetting(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
    }

    @objc private func openSettingsFromMenu() { openSettings() }

    @objc private func installUpdate() { Updater.shared.install() }
    @objc private func pauseInput() { EventTap.pause() }

    /// Quits and opens the app again (needed for macOS to apply some permissions).
    func relaunch() {
        let path = Bundle.main.bundlePath
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? process.run()
        EventTap.stop()
        NSApp.terminate(nil)
    }
    @objc private func resumeInput() { EventTap.resume() }

    /// Checks now and opens the settings, where the result is shown.
    @objc private func checkForUpdates() {
        Updater.shared.check()
        openSettings()
    }

    @objc private func openAccessibilitySettings() { SystemSettingsLink.accessibility() }

    // MARK: - Settings window

    func openSettings() {
        if settingsWindow == nil {
            let controller = NSHostingController(rootView: SettingsView())
            // The window decides its size, not the SwiftUI content. Letting the content
            // resize the window caused layout loops (and a crash) on some pages.
            controller.sizingOptions = []
            let window = NSWindow(contentViewController: controller)
            window.title = "Notch for Mac — Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 760, height: 520)
            window.setContentSize(NSSize(width: 900, height: 640))
            window.center()
            window.setFrameAutosaveName("NotchForMacSettings")
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Launch at login

    private func enableLaunchAtLoginOnFirstRun() {
        let key = "didSetUpLaunchAtLogin"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        try? SMAppService.mainApp.register()
    }
}
