import SwiftUI
import ServiceManagement

// ─────────────────────────────────────────────────────────────────────────────
// The settings window. Every switch is saved immediately.
// ─────────────────────────────────────────────────────────────────────────────

/// Checks the macOS permissions regularly to show their state.
final class PermissionsState: ObservableObject {
    @Published var accessibility = AXIsProcessTrusted()
    @Published var screenRecording = WindowCatalog.hasScreenAccess
    @Published var contacts = ContactNames.isAuthorized
    @Published var scrollForMacRunning = false
    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.refresh() }
    }

    deinit { timer?.invalidate() }

    func refresh() {
        accessibility = AXIsProcessTrusted()
        screenRecording = WindowCatalog.hasScreenAccess
        contacts = ContactNames.isAuthorized
        scrollForMacRunning = !NSRunningApplication
            .runningApplications(withBundleIdentifier: "local.scrollformac").isEmpty
    }
}

enum SystemSettingsLink {
    static func open(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
    static func accessibility() { open("Privacy_Accessibility") }
    static func screenRecording() { open("Privacy_ScreenCapture") }
    static func fullDiskAccess() { open("Privacy_AllFiles") }
    static func contacts() { open("Privacy_Contacts") }
    static func calendars() { open("Privacy_Calendars") }
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case notch = "Notch"
    case layout = "Layout"
    case music = "Music"
    case ai = "AI"
    case tools = "Tools"
    case statistics = "Statistics"
    case windows = "Windows"
    case notifications = "Notifications"
    case scrolling = "Scrolling"
    case apps = "Apps & Cleanup"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .notch: return "rectangle.topthird.inset.filled"
        case .layout: return "square.grid.3x1.below.line.grid.1x2"
        case .music: return "music.note"
        case .ai: return "sparkles"
        case .tools: return "timer"
        case .statistics: return "chart.xyaxis.line"
        case .windows: return "macwindow.on.rectangle"
        case .notifications: return "bell.badge"
        case .scrolling: return "arrow.up.arrow.down"
        case .apps: return "trash"
        }
    }
}

struct SettingsView: View {
    @StateObject private var permissions = PermissionsState()
    @State private var section: SettingsSection = .general

    // A plain sidebar + page layout. (NavigationSplitView hid its sidebar and let
    // pages slide under the title bar on some pages, so it is not used.)
    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(section.rawValue)
                    .font(.title2.weight(.semibold))
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 4)
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        }
        .frame(minWidth: 760, maxWidth: .infinity, minHeight: 520, maxHeight: .infinity)
        .onAppear { CrashReporter.breadcrumb = "Settings page: \(section.rawValue)" }
        .onChange(of: section) { _, newValue in
            CrashReporter.breadcrumb = "Settings page: \(newValue.rawValue)"
            NSLog("Settings page: %@", newValue.rawValue)
        }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsSection.allCases) { item in
                    Button { section = item } label: {
                        Label(item.rawValue, systemImage: item.symbol)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundColor(section == item ? .white : .primary)
                            .background(RoundedRectangle(cornerRadius: 6)
                                .fill(section == item ? Color.accentColor : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
        }
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.6))
    }

    @ViewBuilder private var page: some View {
        switch section {
        case .general: GeneralPane(permissions: permissions)
        case .notch: NotchPane()
        case .layout: LayoutPane()
        case .music: MusicPane()
        case .ai: AIPane()
        case .tools: ToolsPane()
        case .statistics: StatisticsPane()
        case .windows: WindowsPane(permissions: permissions)
        case .notifications: NotificationsPane(permissions: permissions)
        case .scrolling: ScrollingPane(permissions: permissions)
        case .apps: CleanerPane()
        }
    }
}

/// One permission line: a status light and a button to the right System Settings page.
struct PermissionRow: View {
    let title: String
    let granted: Bool
    let explanation: String
    var needsRelaunch = false
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundColor(granted ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(explanation).font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !granted && needsRelaunch {
                    Text("Already on in System Settings? macOS only applies it after the app restarts: click Relaunch App. Still missing? The entry is out of date: run  tccutil reset ScreenCapture local.notchformac  in Terminal, relaunch, allow it again, and relaunch once more.")
                        .font(.caption).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if !granted {
                VStack(alignment: .trailing, spacing: 6) {
                    Button("Open Settings…", action: action)
                    if needsRelaunch {
                        Button("Relaunch App") { AppDelegate.shared?.relaunch() }
                    }
                }
            }
        }
    }
}

struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - General

struct GeneralPane: View {
    @ObservedObject var permissions: PermissionsState
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { newValue in
                        do {
                            if newValue { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                        } catch {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }))
            }
            Section("Permissions") {
                PermissionRow(title: "Accessibility", granted: permissions.accessibility,
                              explanation: "Needed for reverse scrolling, volume keys, Cmd+Tab, Dock previews and Dock badges.",
                              action: SystemSettingsLink.accessibility)
                PermissionRow(title: "Screen & System Audio Recording", granted: permissions.screenRecording,
                              explanation: "Needed for window thumbnails (Cmd+Tab and Dock previews). Without it, app icons are shown.", needsRelaunch: true,
                              action: {
                                  WindowCatalog.requestScreenAccess()
                                  SystemSettingsLink.screenRecording()
                              })
            }
            CrashReportSection()
            UpdatesSection()
            Section {
                HStack {
                    Hint("Everything stays on your Mac. Only the weather asks open-meteo.com for your city's forecast, and the update check asks GitHub for the latest version.")
                    Spacer()
                    Button("Quit Notch for Mac") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Crash report

struct CrashReportSection: View {
    @State private var report = CrashReporter.pendingReport()

    var body: some View {
        if let report {
            Section("Last crash") {
                ScrollView {
                    Text(report)
                        .font(.system(size: 10, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 160)
                HStack {
                    Hint("Stays on your Mac. Copy it and send it to fix the problem.")
                    Spacer()
                    Button("Copy report") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(report, forType: .string)
                    }
                    Button("Dismiss") {
                        CrashReporter.dismiss()
                        self.report = nil
                    }
                }
            }
        }
    }
}

// MARK: - Updates

struct UpdatesSection: View {
    @ObservedObject private var updater = Updater.shared
    @AppStorage(Keys.autoCheckUpdates) private var autoCheck = true

    var body: some View {
        Section("Updates") {
            LabeledContent("Installed version") {
                Text("\(updater.version) (\(updater.currentShortSHA))").textSelection(.enabled)
            }
            status
            Toggle("Check for updates automatically", isOn: $autoCheck)
            Hint("Updates come from github.com/\(updater.repository). The new version is downloaded and built on your Mac, like ./install.sh, and signed with your personal certificate, so your permissions are kept.")
        }
    }

    @ViewBuilder private var status: some View {
        switch updater.state {
        case .idle:
            HStack {
                Text("Not checked yet").foregroundColor(.secondary)
                Spacer()
                Button("Check now") { updater.check() }
            }
        case .checking:
            HStack {
                ProgressView().controlSize(.small)
                Text("Checking GitHub…").foregroundColor(.secondary)
            }
        case .upToDate:
            HStack {
                Label("Notch for Mac is up to date", systemImage: "checkmark.circle.fill")
                    .foregroundColor(.green)
                Spacer()
                if let date = updater.lastCheck {
                    Text("checked \(date.formatted(.relative(presentation: .named)))")
                        .font(.caption).foregroundColor(.secondary)
                }
                Button("Check now") { updater.check() }
            }
        case .available:
            VStack(alignment: .leading, spacing: 8) {
                Label("A new version is available", systemImage: "arrow.down.circle.fill")
                    .foregroundColor(.accentColor).font(.headline)
                if let latest = updater.latest {
                    VStack(alignment: .leading, spacing: 2) {
                        if !latest.title.isEmpty { Text(latest.title) }
                        HStack(spacing: 6) {
                            Text(latest.shortSHA).monospaced()
                            if let date = latest.date { Text("· \(date.formatted(date: .abbreviated, time: .shortened))") }
                            if let ahead = latest.commitsAhead, ahead > 1 { Text("· \(ahead) changes") }
                        }
                        .font(.caption).foregroundColor(.secondary)
                    }
                }
                HStack {
                    Button("Install update") { updater.install() }
                        .buttonStyle(.borderedProminent)
                    Button("See changes on GitHub") {
                        NSWorkspace.shared.open(updater.repositoryURL.appendingPathComponent("commits"))
                    }
                }
            }
        case .installing:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Quitting to update. The app reopens by itself in about a minute.")
                }
                Text(updater.progress).font(.caption).foregroundColor(.secondary).lineLimit(2)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundColor(.orange)
                HStack {
                    Button("Try again") { updater.check() }
                    Button("Show log") { updater.revealLog() }
                }
            }
        }
    }
}

// MARK: - Notch

struct NotchPane: View {
    @AppStorage(Keys.openOnHover) private var openOnHover = true
    @AppStorage(Keys.hoverDelay) private var hoverDelay = 0.15
    @AppStorage(Keys.showOnNonNotchScreens) private var showOnNonNotch = true
    @AppStorage(Keys.expandedWidth) private var expandedWidth = 560.0
    @AppStorage(Keys.accent) private var accent = AccentChoice.white.rawValue
    @AppStorage(Keys.showVolumeHUD) private var showVolume = true
    @AppStorage(Keys.replaceSystemVolumeHUD) private var replaceVolume = false
    @AppStorage(Keys.showChargingHUD) private var showCharging = true

    var body: some View {
        Form {
            Section("Behavior") {
                Toggle("Open the notch when the mouse hovers it", isOn: $openOnHover)
                if openOnHover {
                    LabeledContent("Delay before opening") {
                        HStack {
                            Slider(value: $hoverDelay, in: 0...1, step: 0.05)
                            Text("\(Int(hoverDelay * 1000)) ms").monospacedDigit().frame(width: 60)
                        }
                    }
                } else {
                    Hint("Click the notch to open it.")
                }
                Toggle("Show a notch on screens that don't have one", isOn: $showOnNonNotch)
            }
            Section("Appearance") {
                Picker("Accent color", selection: $accent) {
                    ForEach(AccentChoice.allCases) { choice in
                        Text(choice.label).tag(choice.rawValue)
                    }
                }
                LabeledContent("Width of the open panel") {
                    HStack {
                        Slider(value: $expandedWidth, in: 480...760, step: 10)
                        Text("\(Int(expandedWidth)) px").monospacedDigit().frame(width: 60)
                    }
                }
            }
            Section("Activities") {
                Toggle("Volume", isOn: $showVolume)
                Toggle("Replace the macOS volume overlay", isOn: $replaceVolume).disabled(!showVolume)
                Hint("The volume keys are then handled by Notch for Mac: the grey macOS box disappears and only the notch shows the level.")
                Toggle("Charger plugged in", isOn: $showCharging)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Music

struct MusicPane: View {
    @AppStorage(Keys.showMusicActivity) private var showMusic = true
    @ObservedObject private var media = MediaMonitor.shared
    private let installCommand = "brew install media-control"

    var body: some View {
        Form {
            Section {
                Toggle("Show the music or video that is playing around the notch", isOn: $showMusic)
            }
            Section("Source") {
                if media.source == .mediaControl {
                    Label("media-control is installed: every app is detected (Spotify, Music, YouTube in Safari or Chrome, VLC…).",
                          systemImage: "checkmark.circle.fill")
                        .foregroundColor(.green)
                } else {
                    Label("Basic mode: only Spotify and Music are detected.", systemImage: "info.circle")
                    Hint("To also detect videos and every other app, install the free media-control tool in the Terminal (requires Homebrew, brew.sh):")
                    HStack {
                        Text(installCommand).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(installCommand, forType: .string)
                        }
                    }
                    Hint("In basic mode, macOS asks you to allow Notch for Mac to control Spotify or Music: accept.")
                }
                Button("Detect again") { media.start() }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - AI

struct AIPane: View {
    @AppStorage(Keys.aiEnabled) private var aiEnabled = true
    @AppStorage(Keys.aiWings) private var aiWings = true
    @ObservedObject private var ai = AIMonitor.shared

    var body: some View {
        Form {
            Section {
                Toggle("Track AI usage", isOn: $aiEnabled)
                Toggle("Show a timer around the notch while Claude Code is working", isOn: $aiWings)
                    .disabled(!aiEnabled)
            }
            Section("Today") {
                LabeledContent("Claude Code tokens", value: Format.tokens(ai.today.total))
                LabeledContent("Input / output", value: "\(Format.tokens(ai.today.input)) / \(Format.tokens(ai.today.output))")
                LabeledContent("Cache (write / read)", value: "\(Format.tokens(ai.today.cacheWrite)) / \(Format.tokens(ai.today.cacheRead))")
                if !ai.running.isEmpty {
                    ForEach(ai.running) { tool in
                        LabeledContent(tool.name, value: "open for \(Format.duration(Date().timeIntervalSince(tool.since)))")
                    }
                }
            }
            Section {
                Hint("Claude Code tokens are read from the logs it writes on your Mac (~/.claude). For the Claude, ChatGPT and Cursor apps and for command line tools (codex, gemini, aider, ollama), the time since they were opened is shown. AI used in a web browser cannot be tracked.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tools

struct ToolsPane: View {
    @AppStorage(Keys.calendarEnabled) private var calendarEnabled = true
    @AppStorage(Keys.statsEnabled) private var statsEnabled = true
    @AppStorage(Keys.shelfEnabled) private var shelfEnabled = true
    @AppStorage(Keys.timerWings) private var timerWings = true
    @AppStorage(Keys.pomodoroFocusMinutes) private var focusMinutes = 25.0
    @AppStorage(Keys.pomodoroBreakMinutes) private var breakMinutes = 5.0
    @AppStorage(Keys.weatherEnabled) private var weatherEnabled = true
    @AppStorage(Keys.weatherCity) private var weatherCity = ""
    @AppStorage(Keys.weatherFahrenheit) private var fahrenheit = false
    @ObservedObject private var calendar = CalendarMonitor.shared
    @ObservedObject private var weather = WeatherMonitor.shared

    var body: some View {
        Form {
            Section("Calendar") {
                Toggle("Show the next event", isOn: $calendarEnabled)
                if calendarEnabled && !calendar.authorized {
                    HStack {
                        Hint("Notch for Mac needs access to your calendars (Apple Calendar, and the iCloud or Google accounts added to it).")
                        Spacer()
                        Button("Allow…") { calendar.requestAccess() }
                        Button("Open Settings…") { SystemSettingsLink.calendars() }
                    }
                }
            }
            Section("Weather") {
                Toggle("Show the weather", isOn: $weatherEnabled)
                TextField("City (leave empty to use your location)", text: $weatherCity)
                    .onSubmit { WeatherMonitor.shared.refresh() }
                Toggle("Fahrenheit", isOn: $fahrenheit)
                if let problem = weather.problem { Hint(problem) }
                Hint("Weather comes from open-meteo.com (free, no account). Only the coordinates of the city are sent.")
            }
            Section("Focus timer (Pomodoro)") {
                Stepper("Focus: \(Int(focusMinutes)) min", value: $focusMinutes, in: 5...120, step: 5)
                Stepper("Break: \(Int(breakMinutes)) min", value: $breakMinutes, in: 1...60, step: 1)
                Toggle("Show the countdown around the notch while it runs", isOn: $timerWings)
            }
            Section("Other") {
                Toggle("CPU, memory and temperature", isOn: $statsEnabled)
                Toggle("File shelf (drop files on the notch to keep them at hand)", isOn: $shelfEnabled)
            }
        }
        .formStyle(.grouped)
        .onChange(of: calendarEnabled) { _, _ in calendar.refresh() }
        .onChange(of: weatherEnabled) { _, _ in WeatherMonitor.shared.refresh() }
        .onChange(of: fahrenheit) { _, _ in WeatherMonitor.shared.refresh() }
    }
}

// MARK: - Windows

struct WindowsPane: View {
    @ObservedObject var permissions: PermissionsState
    @AppStorage(Keys.switcherEnabled) private var switcher = true
    @AppStorage(Keys.switcherIncludeHiddenApps) private var includeHidden = true
    @AppStorage(Keys.dockPreviewsEnabled) private var dockPreviews = true

    var body: some View {
        Form {
            Section("Cmd+Tab") {
                Toggle("Show window previews instead of the row of icons", isOn: $switcher)
                Toggle("Also list open apps that have no visible window", isOn: $includeHidden).disabled(!switcher)
                Hint("Cmd+Tab / Cmd+Shift+Tab to move, ← → too, release Cmd to switch, Esc to cancel. You can also click a preview.")
            }
            Section("Dock") {
                Toggle("Show window previews when hovering an app in the Dock", isOn: $dockPreviews)
                Hint("Click a preview to bring that window to the front, like on Windows.")
            }
            Section("Permissions") {
                PermissionRow(title: "Accessibility", granted: permissions.accessibility,
                              explanation: "Needed to catch Cmd+Tab and to watch the Dock.",
                              action: SystemSettingsLink.accessibility)
                PermissionRow(title: "Screen & System Audio Recording", granted: permissions.screenRecording,
                              explanation: "Needed for the thumbnails. After allowing it, quit and reopen Notch for Mac.", needsRelaunch: true,
                              action: {
                                  WindowCatalog.requestScreenAccess()
                                  SystemSettingsLink.screenRecording()
                              })
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Notifications

struct NotificationsPane: View {
    @ObservedObject var permissions: PermissionsState
    @ObservedObject private var messages = MessagesMonitor.shared
    @AppStorage(Keys.notificationsEnabled) private var enabled = false
    @AppStorage(Keys.showBadgeToasts) private var showBadges = true
    @AppStorage(Keys.showMessageContent) private var showMessages = false
    @AppStorage(Keys.useContactNames) private var useContacts = false
    @AppStorage(Keys.toastDuration) private var duration = 4.0

    var body: some View {
        Form {
            Section {
                Toggle("Show notifications in the notch", isOn: $enabled)
                Hint("Off by default: the regular macOS banners (top right) keep working either way. Turn this on to also see them in the notch.")
            }
            if enabled {
                Section("App badges") {
                    Toggle("Alert in the notch when a Dock app gets a notification", isOn: $showBadges)
                    Hint("Works with Messages, Mail, WhatsApp, Discord, Slack… (any app that shows a red badge in the Dock). The app must be in the Dock or open.")
                    LabeledContent("Display time") {
                        HStack {
                            Slider(value: $duration, in: 2...10, step: 1)
                            Text("\(Int(duration)) s").monospacedDigit().frame(width: 40)
                        }
                    }
                }
                Section("iMessage and SMS content") {
                    Toggle("Show the sender and the text of new messages", isOn: $showMessages)
                    if showMessages {
                        PermissionRow(title: "Full Disk Access", granted: messages.status == .active,
                                      explanation: "Needed to read the messages received by the Messages app. Add Notch for Mac to the list, then reopen the app.",
                                      action: SystemSettingsLink.fullDiskAccess)
                        Toggle("Show the contact's name instead of the number", isOn: Binding(
                            get: { useContacts },
                            set: { newValue in
                                useContacts = newValue
                                if newValue { ContactNames.requestAccess() }
                            }))
                        if useContacts && !permissions.contacts {
                            PermissionRow(title: "Contacts", granted: false,
                                          explanation: "Allow Notch for Mac to read your contacts.",
                                          action: SystemSettingsLink.contacts)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Scrolling

struct ScrollingPane: View {
    @ObservedObject var permissions: PermissionsState
    @AppStorage(Keys.scrollEnabled) private var enabled = true
    @AppStorage(Keys.invertMouse) private var invertMouse = true
    @AppStorage(Keys.invertTrackpad) private var invertTrackpad = false
    @AppStorage(Keys.invertHorizontal) private var invertHorizontal = false

    var body: some View {
        Form {
            if permissions.scrollForMacRunning {
                Section {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                        Text("The old \"Scroll for Mac\" app is running: both reversals cancel each other out. Quit it (and uninstall it), Notch for Mac replaces it.")
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Quit Scroll for Mac") {
                            NSRunningApplication.runningApplications(withBundleIdentifier: "local.scrollformac")
                                .forEach { $0.terminate() }
                        }
                    }
                }
            }
            Section {
                Toggle("Reverse scrolling", isOn: $enabled)
            }
            Section("Direction") {
                Toggle("Reverse the mouse wheel (Windows style)", isOn: $invertMouse)
                Toggle("Reverse the trackpad", isOn: $invertTrackpad)
                Toggle("Also reverse horizontal scrolling", isOn: $invertHorizontal)
                Hint("Keep \"Natural scrolling\" on in System Settings → Trackpad. Mouse like Windows and trackpad like Mac: check only the first box.")
            }
            .disabled(!enabled)
            Section {
                PermissionRow(title: "Accessibility", granted: permissions.accessibility,
                              explanation: EventTap.isRunning ? "Reverse scrolling is active."
                                                              : "Reverse scrolling is waiting for this permission.",
                              action: SystemSettingsLink.accessibility)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Apps & Cleanup

struct CleanerPane: View {
    enum Mode: String, CaseIterable { case uninstall = "Uninstall an app", leftovers = "Find leftovers" }

    @StateObject private var model = CleanerModel()
    @State private var mode: Mode = .uninstall
    @State private var search = ""
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if mode == .uninstall { uninstallView } else { leftoversView }

            if let message = model.message {
                Label(message, systemImage: "info.circle").font(.callout)
            }
            Hint("Everything goes to the Trash: you can still put an item back. Empty the Trash to free the space. For a complete scan, give Notch for Mac Full Disk Access.")
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { if model.apps.isEmpty { model.loadApps() } }
    }

    // MARK: Uninstall

    private var filteredApps: [InstalledApp] {
        search.isEmpty ? model.apps : model.apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    private var uninstallView: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 6) {
                TextField("Search", text: $search).textFieldStyle(.roundedBorder)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(filteredApps) { app in
                            let selected = model.selectedApp?.id == app.id
                            Button { model.select(app) } label: {
                                HStack {
                                    Image(nsImage: app.icon).resizable().frame(width: 20, height: 20)
                                    Text(app.name).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .foregroundColor(selected ? .white : .primary)
                                .background(RoundedRectangle(cornerRadius: 6)
                                    .fill(selected ? Color.accentColor : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(4)
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
                .frame(maxHeight: .infinity)
            }
            .frame(width: 220)
            .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 8) {
                if let app = model.selectedApp {
                    HStack {
                        Image(nsImage: app.icon).resizable().frame(width: 40, height: 40)
                        VStack(alignment: .leading) {
                            Text(app.name).font(.headline)
                            Text(app.bundleID).font(.caption).foregroundColor(.secondary)
                        }
                    }
                    Text("Files found with the app:").font(.subheadline)
                    leftoverList(model.appFiles)
                    HStack {
                        Text("Selected: \(AppCleaner.formatted(model.total(of: model.appFiles))) + the app")
                            .font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Button("Uninstall \(app.name)…", role: .destructive) { confirming = true }
                            .disabled(model.busy)
                    }
                    .confirmationDialog("Move \(app.name) and the selected files to the Trash?",
                                        isPresented: $confirming) {
                        Button("Move to Trash", role: .destructive) { model.uninstallSelected() }
                    } message: {
                        Text("The app will be quit first. You can restore everything from the Trash.")
                    }
                } else {
                    Spacer()
                    Text(model.busy ? "Loading apps…" : "Choose an app on the left.")
                        .foregroundColor(.secondary).frame(maxWidth: .infinity)
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: Leftovers

    private var leftoversView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Hint("Looks in your Library for files of apps that are no longer installed. Nothing is selected by default: check what you want to remove.")
                Spacer()
                Button(model.busy ? "Scanning…" : "Scan") { model.scanOrphans() }.disabled(model.busy)
            }
            leftoverList(model.orphans)
            HStack {
                Button("Select all") { model.checked = Set(model.orphans.map(\.id)) }
                Button("Select none") { model.checked = [] }
                Spacer()
                Text("Selected: \(AppCleaner.formatted(model.total(of: model.orphans)))")
                    .font(.caption).foregroundColor(.secondary)
                Button("Move to Trash", role: .destructive) { model.trashCheckedOrphans() }
                    .disabled(model.checked.isEmpty)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func leftoverList(_ items: [Leftover]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(items) { item in
                    Toggle(isOn: Binding(
                        get: { model.checked.contains(item.id) },
                        set: { on in
                            if on { model.checked.insert(item.id) } else { model.checked.remove(item.id) }
                        })) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).lineLimit(1).truncationMode(.middle)
                                Text(item.location + (item.exactMatch ? "" : " · matched by name, check it"))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(AppCleaner.formatted(item.size)).font(.caption).monospacedDigit()
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([item.url])
                            } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless)
                            .help("Show in Finder")
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }
            .padding(6)
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
        .frame(minHeight: 160, maxHeight: .infinity)
    }
}
