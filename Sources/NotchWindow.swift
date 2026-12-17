import Cocoa
import SwiftUI

/// Transparent, borderless window placed at the very top of the screen, above the menu bar.
final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// AppKit normally pushes windows below the menu bar. The notch lives inside the
    /// menu bar area, so keep the frame exactly where we put it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Lets buttons react to the very first click, even though our panels never become active.
/// It also ignores the screen's safe area: on a Mac with a notch, SwiftUI would otherwise
/// push the content down by the notch height, so the drawing would sit below the real notch.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    required init(rootView: Content) {
        super.init(rootView: rootView)
        if #available(macOS 13.3, *) { safeAreaRegions = [] }
        sizingOptions = []
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Puts the notch on the right screen and handles mouse hovering.
final class NotchWindowController {
    static let windowSize = CGSize(width: 860, height: 440)

    private let panel = NotchPanel()
    private var screen: NSScreen?
    private var timer: Timer?
    private var hoverStart: Date?
    private var leaveStart: Date?
    private var observers: [NSObjectProtocol] = []

    init() {
        let host = FirstClickHostingView(rootView: NotchRootView())
        host.frame = NSRect(origin: .zero, size: Self.windowSize)
        panel.contentView = host
        reposition()

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                            object: nil, queue: .main) { [weak self] _ in self?.reposition() })
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification,
                                            object: nil, queue: .main) { [weak self] _ in self?.reposition() })

        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The screen with a notch first, otherwise the main screen (if enabled in the settings).
    private func chooseScreen() -> NSScreen? {
        if let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) { return notched }
        return Prefs.showOnNonNotchScreens ? (NSScreen.main ?? NSScreen.screens.first) : nil
    }

    func reposition() {
        guard let screen = chooseScreen() else {
            self.screen = nil
            panel.orderOut(nil)
            return
        }
        self.screen = screen

        let model = NotchModel.shared
        var size = CGSize(width: 190, height: max(screen.frame.maxY - screen.visibleFrame.maxY, 24))
        var physical = false
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            size = CGSize(width: screen.frame.width - left.width - right.width,
                          height: screen.safeAreaInsets.top)
            physical = true
        }
        if model.notchSize != size { model.notchSize = size }
        if model.hasPhysicalNotch != physical { model.hasPhysicalNotch = physical }

        let w = Self.windowSize
        let frame = NSRect(x: screen.frame.midX - w.width / 2, y: screen.frame.maxY - w.height,
                           width: w.width, height: w.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// Every 50 ms: is the mouse on the notch?
    private func tick() {
        guard let screen, panel.isVisible else { return }
        let model = NotchModel.shared
        let mouse = NSEvent.mouseLocation
        let size = model.size(for: model.layout)
        let ear = NotchModel.ear
        let top = screen.frame.maxY

        // Area currently drawn. Clicks anywhere else go through to the apps below.
        let visible = NSRect(x: screen.frame.midX - size.width / 2 - ear, y: top - size.height,
                             width: size.width + 2 * ear, height: size.height + 2)
        let inside = visible.insetBy(dx: -2, dy: -2).contains(mouse)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }

        // The notch itself, for opening on hover.
        let notch = model.notchSize
        let hot = NSRect(x: screen.frame.midX - notch.width / 2 - 12, y: top - notch.height - 4,
                         width: notch.width + 24, height: notch.height + 6)

        if !model.expanded {
            leaveStart = nil
            if Prefs.openOnHover && (hot.contains(mouse) || (model.layout != .collapsed && inside)) {
                if hoverStart == nil { hoverStart = Date() }
                if let start = hoverStart, Date().timeIntervalSince(start) >= Prefs.hoverDelay {
                    model.expanded = true
                    hoverStart = nil
                }
            } else {
                hoverStart = nil
            }
        } else {
            hoverStart = nil
            if inside {
                leaveStart = nil
            } else {
                if leaveStart == nil { leaveStart = Date() }
                if let start = leaveStart, Date().timeIntervalSince(start) >= 0.3 {
                    model.expanded = false
                    leaveStart = nil
                }
            }
        }
    }
}
