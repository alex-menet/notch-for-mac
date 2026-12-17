import SwiftUI

/// Setting names, stored in the macOS preferences (UserDefaults).
/// The settings window edits them through @AppStorage; the rest of the app reads them here.
enum Keys {
    // Notch
    static let openOnHover = "openOnHover"
    static let hoverDelay = "hoverDelay"
    static let showOnNonNotchScreens = "showOnNonNotchScreens"
    static let expandedWidth = "expandedWidth"
    static let expandedHeight = "expandedHeight"
    static let accent = "accentColorName"

    // Activities shown around the notch
    static let showMusicActivity = "showMusicActivity"
    static let showVolumeHUD = "showVolumeHUD"
    static let replaceSystemVolumeHUD = "replaceSystemVolumeHUD"
    static let showChargingHUD = "showChargingHUD"

    // Notifications (off by default: macOS keeps showing its own banners)
    static let notificationsEnabled = "notificationsEnabled"
    static let showBadgeToasts = "showBadgeToasts"
    static let showMessageContent = "showMessageContent"
    static let useContactNames = "useContactNames"
    static let toastDuration = "toastDuration"

    // AI tracking
    static let aiEnabled = "aiEnabled"
    static let aiWings = "aiWings"

    // Tools
    static let calendarEnabled = "calendarEnabled"
    static let statsEnabled = "statsEnabled"
    static let shelfEnabled = "shelfEnabled"
    static let timerWings = "timerWings"
    static let weatherEnabled = "weatherEnabled"
    static let weatherCity = "weatherCity"
    static let weatherFahrenheit = "weatherFahrenheit"
    static let pomodoroFocusMinutes = "pomodoroFocusMinutes"
    static let pomodoroBreakMinutes = "pomodoroBreakMinutes"

    // Windows
    static let switcherEnabled = "switcherEnabled"
    static let switcherIncludeHiddenApps = "switcherIncludeHiddenApps"
    static let dockPreviewsEnabled = "dockPreviewsEnabled"

    // Scrolling (formerly "Scroll for Mac")
    static let scrollEnabled = "scrollEnabled"
    static let invertMouse = "invertMouse"
    static let invertTrackpad = "invertTrackpad"
    static let invertHorizontal = "invertHorizontal"

    static let didFirstLaunch = "didFirstLaunch"

    // Updates
    static let autoCheckUpdates = "autoCheckUpdates"
    static let lastAnnouncedUpdate = "lastAnnouncedUpdate"

    // Crash-loop protection
    static let cleanExit = "cleanExit"
    static let quickCrashCount = "quickCrashCount"

    /// Default values, used until you change something.
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            openOnHover: true,
            hoverDelay: 0.15,
            showOnNonNotchScreens: true,
            expandedWidth: 560.0,
            expandedHeight: 196.0,
            accent: AccentChoice.white.rawValue,
            showMusicActivity: true,
            showVolumeHUD: true,
            replaceSystemVolumeHUD: false,
            showChargingHUD: true,
            notificationsEnabled: false,
            showBadgeToasts: true,
            showMessageContent: false,
            useContactNames: false,
            toastDuration: 4.0,
            aiEnabled: true,
            aiWings: true,
            calendarEnabled: true,
            statsEnabled: true,
            shelfEnabled: true,
            timerWings: true,
            weatherEnabled: true,
            weatherCity: "",
            weatherFahrenheit: false,
            pomodoroFocusMinutes: 25.0,
            pomodoroBreakMinutes: 5.0,
            switcherEnabled: true,
            switcherIncludeHiddenApps: true,
            dockPreviewsEnabled: true,
            scrollEnabled: true,
            invertMouse: true,
            invertTrackpad: false,
            invertHorizontal: false,
            autoCheckUpdates: true,
        ])
    }
}

/// Fast access to the settings (read on every scroll event and mouse move).
enum Prefs {
    private static var d: UserDefaults { .standard }

    static var openOnHover: Bool { d.bool(forKey: Keys.openOnHover) }
    static var hoverDelay: Double { d.double(forKey: Keys.hoverDelay) }
    static var showOnNonNotchScreens: Bool { d.bool(forKey: Keys.showOnNonNotchScreens) }
    static var expandedWidth: Double { d.double(forKey: Keys.expandedWidth) }
    /// Height of the open notch below the menu bar (150–360 px).
    static var expandedHeight: Double { min(max(d.double(forKey: Keys.expandedHeight), 150), 360) }

    static var showMusicActivity: Bool { d.bool(forKey: Keys.showMusicActivity) }
    static var showVolumeHUD: Bool { d.bool(forKey: Keys.showVolumeHUD) }
    static var replaceSystemVolumeHUD: Bool { showVolumeHUD && d.bool(forKey: Keys.replaceSystemVolumeHUD) }
    static var showChargingHUD: Bool { d.bool(forKey: Keys.showChargingHUD) }

    static var notificationsEnabled: Bool { d.bool(forKey: Keys.notificationsEnabled) }
    static var showBadgeToasts: Bool { notificationsEnabled && d.bool(forKey: Keys.showBadgeToasts) }
    static var showMessageContent: Bool { notificationsEnabled && d.bool(forKey: Keys.showMessageContent) }
    static var useContactNames: Bool { d.bool(forKey: Keys.useContactNames) }
    static var autoCheckUpdates: Bool { d.bool(forKey: Keys.autoCheckUpdates) }
    static var toastDuration: Double { d.double(forKey: Keys.toastDuration) }

    static var aiEnabled: Bool { d.bool(forKey: Keys.aiEnabled) }
    static var aiWings: Bool { aiEnabled && d.bool(forKey: Keys.aiWings) }

    static var calendarEnabled: Bool { d.bool(forKey: Keys.calendarEnabled) }
    static var statsEnabled: Bool { d.bool(forKey: Keys.statsEnabled) }
    static var shelfEnabled: Bool { d.bool(forKey: Keys.shelfEnabled) }
    static var timerWings: Bool { d.bool(forKey: Keys.timerWings) }
    static var weatherEnabled: Bool { d.bool(forKey: Keys.weatherEnabled) }
    static var weatherCity: String { d.string(forKey: Keys.weatherCity) ?? "" }
    static var weatherFahrenheit: Bool { d.bool(forKey: Keys.weatherFahrenheit) }
    static var pomodoroFocusMinutes: Double { max(1, d.double(forKey: Keys.pomodoroFocusMinutes)) }
    static var pomodoroBreakMinutes: Double { max(1, d.double(forKey: Keys.pomodoroBreakMinutes)) }

    static var switcherEnabled: Bool { d.bool(forKey: Keys.switcherEnabled) }
    static var switcherIncludeHiddenApps: Bool { d.bool(forKey: Keys.switcherIncludeHiddenApps) }
    static var dockPreviewsEnabled: Bool { d.bool(forKey: Keys.dockPreviewsEnabled) }

    static var scrollEnabled: Bool { d.bool(forKey: Keys.scrollEnabled) }
    static var invertMouse: Bool { d.bool(forKey: Keys.invertMouse) }
    static var invertTrackpad: Bool { d.bool(forKey: Keys.invertTrackpad) }
    static var invertHorizontal: Bool { d.bool(forKey: Keys.invertHorizontal) }
}

/// Accent colors offered in the settings.
enum AccentChoice: String, CaseIterable, Identifiable {
    case white, blue, purple, pink, orange, green

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .white: return .white
        case .blue: return Color(red: 0.30, green: 0.62, blue: 1.00)
        case .purple: return Color(red: 0.68, green: 0.45, blue: 1.00)
        case .pink: return Color(red: 1.00, green: 0.40, blue: 0.65)
        case .orange: return Color(red: 1.00, green: 0.62, blue: 0.20)
        case .green: return Color(red: 0.30, green: 0.85, blue: 0.45)
        }
    }

    static func from(_ raw: String) -> AccentChoice { AccentChoice(rawValue: raw) ?? .white }
}

/// Small formatting helpers shared by the views.
enum Format {
    /// 1234 → "1.2K", 3_400_000 → "3.4M".
    static func tokens(_ value: Int) -> String {
        switch value {
        case 1_000_000...: return String(format: "%.1fM", Double(value) / 1_000_000)
        case 1_000...: return String(format: "%.1fK", Double(value) / 1_000)
        default: return "\(value)"
        }
    }

    /// 75 → "1:15", 4000 → "1:06:40".
    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// 4000 → "1 h 06", 300 → "5 min".
    static func duration(_ seconds: Double) -> String {
        let minutes = max(0, Int(seconds) / 60)
        if minutes >= 60 { return String(format: "%d h %02d", minutes / 60, minutes % 60) }
        return "\(minutes) min"
    }
}

extension Double {
    /// Int(self) crashes on NaN or infinity (a sensor can report garbage): this never does.
    var safeInt: Int {
        guard isFinite else { return 0 }
        return Int(Swift.min(Swift.max(self.rounded(), -1_000_000_000), 1_000_000_000))
    }
}

extension Array {
    /// The element at `index`, or nil when out of range.
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
