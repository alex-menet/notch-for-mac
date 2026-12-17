import Cocoa

// ─────────────────────────────────────────────────────────────────────────────
// The event tap: one official macOS hook, enabled by the Accessibility
// permission, that sees some input events BEFORE other apps do.
//
// It handles three things:
//   • scroll events: flips their direction if you asked for it;
//   • volume keys: only if "Replace the macOS volume overlay" is on;
//   • Cmd+Tab: opens the window switcher with previews, if it is on.
//
// Key presses are only inspected to spot Cmd+Tab (and Esc/arrows while the
// switcher is open). Nothing is recorded, nothing is sent anywhere.
//
// Safety: every key press and scroll of the whole Mac goes through this tap,
// so it must NEVER wait. It runs on its own thread (not the app's main thread),
// only reads a small thread-safe copy of the settings, and hands all real work
// to the main thread asynchronously. On top of that:
//   • a watchdog lets every event through untouched if the main thread stalls;
//   • if macOS reports the tap as too slow 3 times within a minute, it is
//     switched off (circuit breaker) instead of being turned back on forever;
//   • Control+Option+Command+Esc pauses all input features at any time.
// ─────────────────────────────────────────────────────────────────────────────

/// "Special key" events (volume, brightness…), a.k.a. NX_SYSDEFINED.
private let systemDefinedType: UInt32 = 14

private enum KeyCode {
    static let tab: Int64 = 48
    static let escape: Int64 = 53
    static let returnKey: Int64 = 36
    static let left: Int64 = 123
    static let right: Int64 = 124
}

/// Everything the tap thread needs, protected by a lock. The tap never touches
/// UserDefaults, AppKit or SwiftUI directly.
final class TapState {
    struct Config {
        var scrollEnabled = true
        var invertMouse = true
        var invertTrackpad = false
        var invertHorizontal = false
        var switcherEnabled = true
        var replaceVolumeHUD = false
    }

    static let shared = TapState()

    private let lock = NSLock()
    private var _config = Config()
    private var _switcherActive = false
    private var _mainResponsive = true
    private var _paused = false
    private var timeouts: [Date] = []

    var config: Config { lock.guarded { _config } }
    var switcherActive: Bool {
        get { lock.guarded { _switcherActive } }
        set { lock.guarded { _switcherActive = newValue } }
    }
    var mainResponsive: Bool {
        get { lock.guarded { _mainResponsive } }
        set { lock.guarded { _mainResponsive = newValue } }
    }
    /// Paused by the user, the safe mode or the circuit breaker: every event passes untouched.
    var paused: Bool {
        get { lock.guarded { _paused } }
        set { lock.guarded { _paused = newValue } }
    }

    /// Records a "too slow" report from macOS. True when it happened 3 times within a minute.
    func registerTimeout() -> Bool {
        lock.guarded {
            let now = Date()
            timeouts = timeouts.filter { now.timeIntervalSince($0) < 60 } + [now]
            return timeouts.count >= 3
        }
    }

    func clearTimeouts() { lock.guarded { timeouts.removeAll() } }

    /// Called on the main thread whenever the settings change.
    func reloadConfig() {
        let fresh = Config(scrollEnabled: Prefs.scrollEnabled, invertMouse: Prefs.invertMouse,
                           invertTrackpad: Prefs.invertTrackpad, invertHorizontal: Prefs.invertHorizontal,
                           switcherEnabled: Prefs.switcherEnabled, replaceVolumeHUD: Prefs.replaceSystemVolumeHUD)
        lock.guarded { _config = fresh }
    }
}

/// Flips a scroll event. Axis 1 = vertical, axis 2 = horizontal.
private func reverse(_ event: CGEvent, horizontal: Bool) {
    // Read every value BEFORE writing: setting one field can make
    // macOS recompute the others.
    let delta1 = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
    let fixed1 = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
    let point1 = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)

    let delta2 = event.getIntegerValueField(.scrollWheelEventDeltaAxis2)
    let fixed2 = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
    let point2 = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)

    event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -delta1)
    event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -fixed1)
    event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -point1)

    if horizontal {
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: -delta2)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: -fixed2)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: -point2)
    }
}

/// Volume keys. Returns true when we handled the key ourselves
/// (macOS then does not show its own volume overlay).
private func handleMediaKey(_ event: CGEvent, config: TapState.Config) -> Bool {
    guard config.replaceVolumeHUD,
          let ns = NSEvent(cgEvent: event),
          ns.subtype.rawValue == 8 else { return false }

    let keyCode = (ns.data1 & 0xFFFF_0000) >> 16
    let keyFlags = ns.data1 & 0x0000_FFFF
    let isDown = ((keyFlags & 0xFF00) >> 8) == 0x0A

    // 0 = volume up, 1 = volume down, 7 = mute
    guard keyCode == 0 || keyCode == 1 || keyCode == 7 else { return false }
    if isDown {
        DispatchQueue.main.async {
            switch keyCode {
            case 0: VolumeMonitor.shared.step(by: 1.0 / 16.0)
            case 1: VolumeMonitor.shared.step(by: -1.0 / 16.0)
            default: VolumeMonitor.shared.toggleMute()
            }
        }
    }
    return true
}

/// Cmd+Tab and the keys used while the switcher is open.
/// Returns true when the key must be swallowed. Never blocks.
private func handleKey(_ event: CGEvent, isDown: Bool, config: TapState.Config) -> Bool {
    let state = TapState.shared
    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
    let flags = event.flags

    // Emergency switch: Control+Option+Command+Esc pauses every input feature.
    if keyCode == KeyCode.escape && flags.contains(.maskCommand) && flags.contains(.maskControl)
        && flags.contains(.maskAlternate) {
        if isDown {
            state.paused = true
            state.switcherActive = false
            DispatchQueue.main.async { EventTap.didPause(reason: .shortcut) }
        }
        return true
    }

    let commandOnly = flags.contains(.maskCommand)
        && !flags.contains(.maskControl) && !flags.contains(.maskAlternate)
    if keyCode == KeyCode.tab && commandOnly && config.switcherEnabled {
        if isDown {
            state.switcherActive = true
            let backwards = flags.contains(.maskShift)
            DispatchQueue.main.async { WindowSwitcher.shared.step(backwards: backwards) }
        }
        return true
    }

    guard state.switcherActive else { return false }
    let action: (() -> Void)?
    switch keyCode {
    case KeyCode.escape: action = { WindowSwitcher.shared.cancel() }
    case KeyCode.left: action = { WindowSwitcher.shared.step(backwards: true) }
    case KeyCode.right: action = { WindowSwitcher.shared.step(backwards: false) }
    case KeyCode.returnKey: action = { WindowSwitcher.shared.commit() }
    default: action = nil
    }
    guard let action else { return false }
    if isDown {
        if keyCode == KeyCode.escape || keyCode == KeyCode.returnKey { state.switcherActive = false }
        DispatchQueue.main.async(execute: action)
    }
    return true
}

/// Called by macOS for every event we listen to, on the tap's own thread.
private let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    let pass = Unmanaged.passUnretained(event)
    let state = TapState.shared

    switch type {
    case .tapDisabledByTimeout:
        // Circuit breaker: re-enable, unless it keeps happening.
        if state.registerTimeout() {
            state.paused = true
            state.switcherActive = false
            DispatchQueue.main.async { EventTap.didPause(reason: .tooSlow) }
        } else if let tap = EventTap.machPort {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        return pass

    case .tapDisabledByUserInput:
        if let tap = EventTap.machPort { CGEvent.tapEnable(tap: tap, enable: true) }
        return pass

    default:
        break
    }

    let config = state.config
    let keyLike = type == .keyDown || type == .keyUp
    if state.paused { return pass }
    // Main thread frozen: never hold keys or Cmd+Tab hostage. Scrolling still works.
    if !state.mainResponsive && type != .scrollWheel {
        if state.switcherActive { state.switcherActive = false }
        return pass
    }

    switch type {
    case .scrollWheel:
        // Trackpad (and Magic Mouse) = "continuous", pixel-precise scrolling.
        // Classic mouse wheel = scrolling in notches.
        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        if config.scrollEnabled && (isContinuous ? config.invertTrackpad : config.invertMouse) {
            reverse(event, horizontal: config.invertHorizontal)
        }
        return pass

    case _ where keyLike:
        return handleKey(event, isDown: type == .keyDown, config: config) ? nil : pass

    case .flagsChanged:
        // Releasing Cmd validates the window picked in the switcher.
        if state.switcherActive && !event.flags.contains(.maskCommand) {
            state.switcherActive = false
            DispatchQueue.main.async { WindowSwitcher.shared.commit() }
        }
        return pass

    default:
        if type.rawValue == systemDefinedType {
            return handleMediaKey(event, config: config) ? nil : pass
        }
        return pass
    }
}

enum EventTap {
    enum PauseReason { case shortcut, tooSlow, safeMode, user }

    /// The tap itself (read from the tap thread to re-enable it).
    fileprivate(set) static var machPort: CFMachPort?
    private static var thread: Thread?
    private static var watchdog: DispatchSourceTimer?
    private static var heartbeat: Timer?
    private static var lastBeat = Date()
    private static let beatLock = NSLock()

    static var isRunning: Bool { machPort != nil }
    static var isPaused: Bool { TapState.shared.paused }
    private(set) static var pauseReason: PauseReason?

    /// Does the app have the Accessibility permission?
    static func hasPermission(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Starts listening on a dedicated thread. Returns false if the permission is missing.
    @discardableResult
    static func start() -> Bool {
        if machPort != nil { return true }

        var mask = CGEventMask(0)
        for type in [CGEventType.scrollWheel, .keyDown, .keyUp, .flagsChanged] {
            mask |= CGEventMask(1) << CGEventMask(type.rawValue)
        }
        mask |= CGEventMask(1) << CGEventMask(systemDefinedType)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: tapCallback,
            userInfo: nil
        ) else {
            return false
        }
        machPort = tap
        TapState.shared.reloadConfig()

        let thread = Thread {
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        thread.name = "Notch for Mac event tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        self.thread = thread

        startWatchdog()
        return true
    }

    /// The main thread beats 4 times a second; a background timer checks the beat.
    private static func startWatchdog() {
        let beat = Timer(timeInterval: 0.25, repeats: true) { _ in
            beatLock.guarded { lastBeat = Date() }
        }
        RunLoop.main.add(beat, forMode: .common)
        heartbeat = beat

        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
        timer.schedule(deadline: .now() + 1, repeating: 0.5)
        timer.setEventHandler {
            let silence = Date().timeIntervalSince(beatLock.guarded { lastBeat })
            let responsive = silence < 1.5
            if TapState.shared.mainResponsive != responsive {
                TapState.shared.mainResponsive = responsive
                if !responsive { TapState.shared.switcherActive = false }
            }
        }
        timer.resume()
        watchdog = timer
    }

    /// Removes the hook completely (before quitting for an update, or on quit).
    /// After this, macOS no longer routes any key press or scroll through the app.
    static func stop() {
        TapState.shared.paused = true
        TapState.shared.switcherActive = false
        if let tap = machPort {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        machPort = nil
        if let thread {
            let stopper = RunLoopStopper()
            stopper.perform(#selector(RunLoopStopper.stop), on: thread, with: nil, waitUntilDone: false)
        }
        thread = nil
        watchdog?.cancel()
        watchdog = nil
        heartbeat?.invalidate()
        heartbeat = nil
    }

    /// Lets every event through untouched (scrolling, Cmd+Tab and volume keys back to macOS).
    static func pause(reason: PauseReason = .user) {
        TapState.shared.paused = true
        TapState.shared.switcherActive = false
        didPause(reason: reason)
    }

    static func resume() {
        TapState.shared.clearTimeouts()
        pauseReason = nil
        TapState.shared.reloadConfig()
        TapState.shared.paused = false
        if let tap = machPort { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Main thread: tell the user what happened and close the switcher.
    static func didPause(reason: PauseReason) {
        pauseReason = reason
        // Fully switched off: macOS no longer routes any event through the app.
        if let tap = machPort { CGEvent.tapEnable(tap: tap, enable: false) }
        WindowSwitcher.shared.cancel()
        let body: String
        switch reason {
        case .shortcut: body = "Paused with Control+Option+Command+Esc. Resume from the menu bar icon."
        case .tooSlow: body = "macOS reported input delays, so scrolling, Cmd+Tab and volume keys were handed back to macOS. Resume from the menu bar icon."
        case .safeMode: body = "Started in safe mode after unexpected quits. Resume from the menu bar icon."
        case .user: return
        }
        NotchModel.shared.show(.toast(Toast(icon: nil, title: "Input features paused", body: body,
                                            action: { AppDelegate.shared?.openSettings() })),
                               seconds: 8)
    }
}

/// Stops the tap thread's run loop from inside that thread.
private final class RunLoopStopper: NSObject {
    @objc func stop() { CFRunLoopStop(CFRunLoopGetCurrent()) }
}

extension NSLock {
    /// Runs `body` while holding the lock.
    func guarded<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
