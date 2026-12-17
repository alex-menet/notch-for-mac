import Cocoa
import ScreenCaptureKit

// ─────────────────────────────────────────────────────────────────────────────
// Everything about other apps' windows, shared by the Cmd+Tab switcher and the
// Dock previews: listing them, taking thumbnails, bringing one to the front.
//
// Thumbnails use ScreenCaptureKit and need the "Screen & System Audio
// Recording" permission. Without it, app icons are shown instead.
// ─────────────────────────────────────────────────────────────────────────────

/// Small helpers around the Accessibility API.
enum AX {
    static func value(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    static func children(of element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    static func point(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        guard let raw = value(element, attribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(raw as! AXValue, .cgPoint, &point) ? point : nil
    }

    static func size(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        guard let raw = value(element, attribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(raw as! AXValue, .cgSize, &size) ? size : nil
    }

    /// Frame of an element, converted to Cocoa screen coordinates (origin bottom-left).
    static func frame(of element: AXUIElement) -> CGRect? {
        guard let p = point(element, kAXPositionAttribute), let s = size(element, kAXSizeAttribute),
              let primary = NSScreen.screens.first else { return nil }
        return CGRect(x: p.x, y: primary.frame.height - p.y - s.height, width: s.width, height: s.height)
    }
}

/// Private but long-standing macOS function (used by most window managers)
/// that gives the window number behind an Accessibility window.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

struct WindowInfo: Identifiable, Equatable {
    /// 0 when the entry stands for an app with no visible window.
    let windowID: CGWindowID
    let pid: pid_t
    let appName: String
    let title: String
    let isMinimized: Bool

    var id: String { "\(pid)-\(windowID)-\(title)" }
    var app: NSRunningApplication? { NSRunningApplication(processIdentifier: pid) }
    var icon: NSImage? { app?.icon }
    var displayTitle: String { title.isEmpty ? appName : title }
}

final class WindowCatalog: ObservableObject {
    static let shared = WindowCatalog()

    /// Latest thumbnail of each window.
    @Published private(set) var thumbnails: [CGWindowID: NSImage] = [:]

    /// CGPreflightScreenCaptureAccess() is cached by macOS for the life of the process:
    /// after you turn the permission on, it can keep saying "no" until the app restarts.
    /// A successful ScreenCaptureKit call is the real proof, so both are checked.
    static var hasScreenAccess: Bool { CGPreflightScreenCaptureAccess() || screenAccessConfirmed }
    private(set) static var screenAccessConfirmed = false
    private static var probing = false

    /// Asks ScreenCaptureKit directly (does nothing if access is already known).
    static func probeScreenAccess() {
        guard !hasScreenAccess, !probing else { return }
        probing = true
        Task {
            let ok = (try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)) != nil
            await MainActor.run {
                if ok { screenAccessConfirmed = true }
                probing = false
            }
        }
    }
    static func requestScreenAccess() { CGRequestScreenCaptureAccess() }

    private var myPID: pid_t { ProcessInfo.processInfo.processIdentifier }

    // MARK: - Listing

    /// Visible windows, front-most first. Optionally only those of one app.
    func visibleWindows(pid filter: pid_t? = nil) -> [WindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }

        var result: [WindowInfo] = []
        for entry in raw {
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let windowID = entry[kCGWindowNumber as String] as? CGWindowID,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != myPID,
                  filter == nil || filter == pid,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width >= 80, bounds.height >= 60,
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular else { continue }
            if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha <= 0.01 { continue }

            result.append(WindowInfo(windowID: windowID, pid: pid,
                                     appName: app.localizedName ?? "",
                                     title: entry[kCGWindowName as String] as? String ?? "",
                                     isMinimized: false))
        }
        return result
    }

    /// Minimized windows of one app (they are not "on screen", so we ask Accessibility).
    func minimizedWindows(of app: NSRunningApplication) -> [WindowInfo] {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        let windows = AX.value(axApp, kAXWindowsAttribute) as? [AXUIElement] ?? []
        return windows.compactMap { window in
            guard (AX.value(window, kAXMinimizedAttribute) as? Bool) == true else { return nil }
            var id = CGWindowID(0)
            _ = _AXUIElementGetWindow(window, &id)
            return WindowInfo(windowID: id, pid: app.processIdentifier, appName: app.localizedName ?? "",
                              title: AX.string(window, kAXTitleAttribute) ?? "", isMinimized: true)
        }
    }

    /// Open apps that have no visible window (hidden or minimized), one entry each.
    func appsWithoutVisibleWindows(excluding pids: Set<pid_t>) -> [WindowInfo] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != myPID
                && !pids.contains($0.processIdentifier) && $0.bundleIdentifier != "com.apple.finder" }
            .map { WindowInfo(windowID: 0, pid: $0.processIdentifier, appName: $0.localizedName ?? "",
                              title: "", isMinimized: false) }
    }

    // MARK: - Thumbnails

    /// Takes fresh thumbnails of the given windows, in the background.
    func refreshThumbnails(for ids: [CGWindowID], maxSide: CGFloat = 420) {
        let wanted = ids.filter { $0 != 0 }
        guard Self.hasScreenAccess, !wanted.isEmpty else { return }

        Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(
                true, onScreenWindowsOnly: false) else { return }
            for id in wanted {
                guard let window = content.windows.first(where: { $0.windowID == id }) else { continue }
                let filter = SCContentFilter(desktopIndependentWindow: window)
                let config = SCStreamConfiguration()
                let scale = min(1, maxSide / max(window.frame.width, window.frame.height, 1))
                config.width = max(1, Int(window.frame.width * scale * 2))   // ×2 for Retina sharpness
                config.height = max(1, Int(window.frame.height * scale * 2))
                config.showsCursor = false
                guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter,
                                                                              configuration: config) else { continue }
                let picture = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
                await MainActor.run {
                    self.thumbnails[id] = picture
                    // Keep memory bounded: forget thumbnails of windows not asked for lately.
                    if self.thumbnails.count > 80 {
                        let keep = Set(wanted)
                        self.thumbnails = self.thumbnails.filter { keep.contains($0.key) }
                    }
                }
            }
        }
    }

    // MARK: - Bringing a window to the front

    func focus(_ info: WindowInfo) {
        guard let app = NSRunningApplication(processIdentifier: info.pid) else { return }
        if app.isHidden { app.unhide() }

        let axApp = AXUIElementCreateApplication(info.pid)
        let windows = AX.value(axApp, kAXWindowsAttribute) as? [AXUIElement] ?? []

        var target: AXUIElement?
        if info.windowID != 0 {
            target = windows.first { window in
                var id = CGWindowID(0)
                return _AXUIElementGetWindow(window, &id) == .success && id == info.windowID
            }
            if target == nil, !info.title.isEmpty {
                target = windows.first { AX.string($0, kAXTitleAttribute) == info.title }
            }
        } else {
            target = windows.first
        }

        if let target {
            if (AX.value(target, kAXMinimizedAttribute) as? Bool) == true {
                AXUIElementSetAttributeValue(target, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            AXUIElementSetAttributeValue(target, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(target, kAXRaiseAction as CFString)
            app.activate()
        } else if let url = app.bundleURL {
            // No window at all: behave like a click on the Dock icon (reopens a window).
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        } else {
            app.activate()
        }
    }
}
