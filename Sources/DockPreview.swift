import Cocoa
import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
// Window previews when hovering an app in the Dock (like on Windows).
//
// The Dock is observed through Accessibility: when the mouse moves over an
// icon, the Dock "selects" it and macOS notifies us. We then show the app's
// windows above the icon; a click brings that window to the front.
// ─────────────────────────────────────────────────────────────────────────────

final class DockPreviewModel: ObservableObject {
    @Published var appName = ""
    @Published var windows: [WindowInfo] = []
}

/// Called by macOS when the Dock selection changes (no captures allowed: C callback).
private let dockCallback: AXObserverCallback = { _, _, _, _ in
    DispatchQueue.main.async { DockPreview.shared.selectionChanged() }
}

final class DockPreview {
    static let shared = DockPreview()

    let model = DockPreviewModel()
    private var observer: AXObserver?
    private var dockPID: pid_t = 0
    private var dockList: AXUIElement?
    private var watchTimer: Timer?
    private var hideTimer: Timer?
    private var outsideSince: Date?
    private var clickMonitor: Any?
    /// Icon whose preview was closed by a click: not shown again until the mouse
    /// moves to another icon (so the Dock's own menu stays visible).
    private var dismissedURL: URL?

    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.contentView = FirstClickHostingView(rootView: DockPreviewView(model: model))
        return panel
    }()

    func start() {
        watchTimer?.invalidate()
        // The Dock can restart (and the setting can change): check every few seconds.
        watchTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.ensureObserver()
        }
        ensureObserver()

        // A click on the Dock (right-click menu, opening an app…) closes the preview.
        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
                    self?.clickedOutside()
                }
        }
    }

    private func clickedOutside() {
        guard panel.isVisible else { return }
        // Clicks on the panel itself go to the panel, not to this global monitor.
        dismissedURL = selectedItemURL()
        hide()
    }

    private func selectedItemURL() -> URL? {
        guard let list = dockList,
              let item = (AX.value(list, kAXSelectedChildrenAttribute) as? [AXUIElement])?.first
        else { return nil }
        return (AX.value(item, kAXURLAttribute) as? URL)?.standardizedFileURL
    }

    private func ensureObserver() {
        guard Prefs.dockPreviewsEnabled, AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else {
            teardown()
            return
        }
        if observer != nil && dock.processIdentifier == dockPID { return }
        teardown()

        dockPID = dock.processIdentifier
        let axDock = AXUIElementCreateApplication(dockPID)
        guard let list = AX.children(of: axDock).first(where: { AX.string($0, kAXRoleAttribute) == kAXListRole })
        else { return }

        var created: AXObserver?
        guard AXObserverCreate(dockPID, dockCallback, &created) == .success, let created else { return }
        AXObserverAddNotification(created, list, kAXSelectedChildrenChangedNotification as CFString, nil)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
        dockList = list
    }

    private func teardown() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        dockList = nil
        hide()
    }

    /// The mouse moved to another Dock icon (or left the Dock).
    func selectionChanged() {
        guard Prefs.dockPreviewsEnabled, let list = dockList else { return }
        let selected = AX.value(list, kAXSelectedChildrenAttribute) as? [AXUIElement] ?? []

        guard let item = selected.first else {
            dismissedURL = nil
            watchForExit() // the mouse left the Dock: maybe it is heading to the panel
            return
        }
        let itemURL = (AX.value(item, kAXURLAttribute) as? URL)?.standardizedFileURL
        if let dismissedURL {
            if itemURL == dismissedURL { return }   // still on the icon that was clicked
            self.dismissedURL = nil
        }
        guard AX.string(item, kAXSubroleAttribute) == "AXApplicationDockItem",
              let url = AX.value(item, kAXURLAttribute) as? URL,
              let app = NSWorkspace.shared.runningApplications.first(where: {
                  $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }),
              let iconFrame = AX.frame(of: item)
        else {
            hide() // another kind of Dock item, or an app that is not running
            return
        }

        let catalog = WindowCatalog.shared
        let windows = catalog.visibleWindows(pid: app.processIdentifier) + catalog.minimizedWindows(of: app)
        guard !windows.isEmpty else {
            hide()
            return
        }
        model.appName = app.localizedName ?? ""
        model.windows = windows
        catalog.refreshThumbnails(for: windows.map(\.windowID), maxSide: 300)
        show(above: iconFrame, count: windows.count)
    }

    private func show(above icon: CGRect, count: Int) {
        let cardWidth: CGFloat = 200, spacing: CGFloat = 10
        let visible = min(count, 6)
        let size = CGSize(width: CGFloat(visible) * (cardWidth + spacing) + spacing + 8, height: 186)

        let screen = NSScreen.screens.first { $0.frame.intersects(icon) } ?? NSScreen.main
        guard let screen else { return }
        let bounds = screen.frame

        var origin: CGPoint
        if icon.minX <= bounds.minX + 4 {            // Dock on the left
            origin = CGPoint(x: icon.maxX + 8, y: icon.midY - size.height / 2)
        } else if icon.maxX >= bounds.maxX - 4 {     // Dock on the right
            origin = CGPoint(x: icon.minX - size.width - 8, y: icon.midY - size.height / 2)
        } else {                                     // Dock at the bottom
            origin = CGPoint(x: icon.midX - size.width / 2, y: icon.maxY + 8)
        }
        origin.x = min(max(origin.x, bounds.minX + 8), bounds.maxX - size.width - 8)
        origin.y = min(max(origin.y, bounds.minY + 8), bounds.maxY - size.height - 8)

        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        watchForExit()
    }

    /// Keeps the panel while the mouse is on the Dock icon or on the panel itself.
    private func watchForExit() {
        guard panel.isVisible else { return }
        hideTimer?.invalidate()
        outsideSince = nil
        hideTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let overPanel = self.panel.frame.insetBy(dx: -12, dy: -12).contains(NSEvent.mouseLocation)
            let overIcon = !((self.dockList.flatMap { AX.value($0, kAXSelectedChildrenAttribute) as? [AXUIElement] }) ?? []).isEmpty
            if overPanel || overIcon {
                self.outsideSince = nil
            } else if let since = self.outsideSince {
                if Date().timeIntervalSince(since) > 0.35 { self.hide() }
            } else {
                self.outsideSince = Date()
            }
        }
    }

    func hide() {
        hideTimer?.invalidate()
        hideTimer = nil
        panel.orderOut(nil)
    }

    func open(_ window: WindowInfo) {
        hide()
        WindowCatalog.shared.focus(window)
    }
}

struct DockPreviewView: View {
    @ObservedObject var model: DockPreviewModel
    @ObservedObject private var catalog = WindowCatalog.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.appName).font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                .padding(.leading, 6)
            HStack(spacing: 10) {
                ForEach(model.windows.prefix(6)) { window in
                    DockPreviewCard(window: window, thumbnail: catalog.thumbnails[window.windowID])
                        .onTapGesture { DockPreview.shared.open(window) }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16).fill(.ultraThinMaterial))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.12)))
        .preferredColorScheme(.dark)
    }
}

struct DockPreviewCard: View {
    let window: WindowInfo
    let thumbnail: NSImage?
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35))
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fit).padding(3)
                } else if let icon = window.icon {
                    Image(nsImage: icon).resizable().frame(width: 48, height: 48)
                        .opacity(window.isMinimized ? 0.6 : 0.9)
                }
                if window.isMinimized {
                    Text("Minimized").font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Capsule().fill(Color.black.opacity(0.6)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(5)
                }
            }
            .frame(width: 200, height: 120)
            Text(window.displayTitle).font(.system(size: 10)).foregroundColor(.white.opacity(0.85))
                .lineLimit(1).frame(width: 190)
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 10).fill(hovering ? Color.white.opacity(0.15) : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
