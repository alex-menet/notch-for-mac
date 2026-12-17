import SwiftUI

/// A short alert shown under the notch (new message, notification…).
struct Toast: Identifiable, Equatable {
    let id = UUID()
    var icon: NSImage?
    var title: String
    var body: String
    var appURL: URL?
    var date = Date()
    /// Runs on click instead of opening `appURL`.
    var action: (() -> Void)? = nil

    static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

/// What the notch shows briefly on top of everything else.
enum HUD: Equatable {
    case volume(level: Float, muted: Bool)
    case battery(percent: Int, charging: Bool)
    case toast(Toast)
}

/// The shapes the notch can take.
enum NotchLayout: Equatable {
    case collapsed   // just the notch
    case wings       // notch + two "wings" (music, volume, charging, AI)
    case toast       // notch + an alert banner below it
    case expanded    // big panel (on hover)
}

/// What the wings currently show, by priority.
enum WingsContent: Equatable {
    case volume(level: Float, muted: Bool)
    case battery(percent: Int)
    case timer
    case music
    case ai
}

/// Pages of the open panel.
enum PanelTab: String, CaseIterable {
    case home, tools, shelf

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .tools: return "square.grid.2x2.fill"
        case .shelf: return "tray.full.fill"
        }
    }
}

/// Shared state of the notch.
final class NotchModel: ObservableObject {
    static let shared = NotchModel()

    @Published var expanded = false
    @Published var tab: PanelTab = .home
    @Published private(set) var hud: HUD?
    @Published var notchSize = CGSize(width: 190, height: 32)
    @Published var hasPhysicalNotch = false
    @Published private(set) var recentToasts: [Toast] = []

    private var hudWork: DispatchWorkItem?

    /// Radius of the small rounded "ears" at the top of the notch.
    static let ear: CGFloat = 6

    func show(_ hud: HUD, seconds: Double) {
        if case .toast(let toast) = hud {
            recentToasts.insert(toast, at: 0)
            if recentToasts.count > 6 { recentToasts.removeLast() }
        }
        self.hud = hud
        hudWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hud = nil }
        hudWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func dismissHUD() {
        hudWork?.cancel()
        hud = nil
    }

    var wingWidth: CGFloat { notchSize.height + 30 }

    var wings: WingsContent? {
        switch hud {
        case .volume(let level, let muted): return .volume(level: level, muted: muted)
        case .battery(let percent, _): return .battery(percent: percent)
        default: break
        }
        if Prefs.timerWings, FocusTimer.shared.isRunning { return .timer }
        if Prefs.showMusicActivity, MediaMonitor.shared.nowPlaying?.playing == true { return .music }
        if Prefs.aiWings, AIMonitor.shared.claudeCodeWorking { return .ai }
        return nil
    }

    var layout: NotchLayout {
        if expanded { return .expanded }
        if case .toast = hud { return .toast }
        return wings == nil ? .collapsed : .wings
    }

    /// Size of the content (without the "ears") for a given layout.
    func size(for layout: NotchLayout) -> CGSize {
        let w = notchSize.width, h = notchSize.height
        switch layout {
        case .collapsed: return notchSize
        case .wings: return CGSize(width: w + 2 * wingWidth, height: h)
        case .toast: return CGSize(width: max(w + 2 * wingWidth + 120, 400), height: h + 62)
        case .expanded: return CGSize(width: max(CGFloat(Prefs.expandedWidth), w + 200), height: h + 196)
        }
    }
}
