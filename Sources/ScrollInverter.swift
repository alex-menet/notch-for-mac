import Cocoa

// ─────────────────────────────────────────────────────────────────────────────
// The heart of the app: an "event tap".
//
// macOS lets an authorized app (Accessibility permission) intercept mouse
// events BEFORE they reach other apps. We only listen to scroll events
// (scrollWheel), flip the sign of the scroll deltas when needed, and let the
// event through.
//
// Nothing is logged or sent anywhere: the app has no network access.
// It ONLY sees scroll events — not the keyboard, not clicks.
// ─────────────────────────────────────────────────────────────────────────────

/// Settings, kept in memory so they can be read very quickly on every scroll,
/// and saved to the macOS preferences (UserDefaults).
enum Prefs {
    private static let defaults = UserDefaults.standard

    static var invertMouse: Bool = load("invertMouse", default: true) {
        didSet { defaults.set(invertMouse, forKey: "invertMouse") }
    }
    static var invertTrackpad: Bool = load("invertTrackpad", default: false) {
        didSet { defaults.set(invertTrackpad, forKey: "invertTrackpad") }
    }
    static var invertHorizontal: Bool = load("invertHorizontal", default: false) {
        didSet { defaults.set(invertHorizontal, forKey: "invertHorizontal") }
    }

    private static func load(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? value
    }
}

/// Reference to the event tap, so it can be re-enabled if macOS turns it off.
private var eventTap: CFMachPort?

/// Reverses the direction of a scroll event.
/// Axis 1 = vertical, axis 2 = horizontal.
private func reverse(_ event: CGEvent, horizontal: Bool) {
    // Read every value BEFORE writing: changing one field can make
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

/// Called by macOS for every scroll event.
private let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    // macOS disables an event tap it considers too slow: turn it back on.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
        return Unmanaged.passUnretained(event)
    }

    guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }

    // Trackpad (and Magic Mouse) = "continuous" scrolling (pixel-precise).
    // Regular mouse wheel = scrolling in notches.
    let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
    let shouldInvert = isContinuous ? Prefs.invertTrackpad : Prefs.invertMouse

    if shouldInvert {
        reverse(event, horizontal: Prefs.invertHorizontal)
    }
    return Unmanaged.passUnretained(event)
}

enum ScrollInverter {
    static var isRunning: Bool { eventTap != nil }

    /// Does the app have the Accessibility permission?
    static func hasPermission(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Starts intercepting scroll events. Returns false if permission is missing.
    @discardableResult
    static func start() -> Bool {
        if eventTap != nil { return true }

        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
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

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        return true
    }
}
