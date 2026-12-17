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
// ─────────────────────────────────────────────────────────────────────────────

/// Kept so the tap can be re-enabled if macOS turns it off.
private var eventTap: CFMachPort?

/// "Special key" events (volume, brightness…), a.k.a. NX_SYSDEFINED.
private let systemDefinedType: UInt32 = 14

private enum KeyCode {
    static let tab: Int64 = 48
    static let escape: Int64 = 53
    static let returnKey: Int64 = 36
    static let left: Int64 = 123
    static let right: Int64 = 124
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
private func handleMediaKey(_ event: CGEvent) -> Bool {
    guard Prefs.replaceSystemVolumeHUD,
          let ns = NSEvent(cgEvent: event),
          ns.subtype.rawValue == 8 else { return false }

    let keyCode = (ns.data1 & 0xFFFF_0000) >> 16
    let keyFlags = ns.data1 & 0x0000_FFFF
    let isDown = ((keyFlags & 0xFF00) >> 8) == 0x0A

    // 0 = volume up, 1 = volume down, 7 = mute
    guard keyCode == 0 || keyCode == 1 || keyCode == 7 else { return false }
    if isDown {
        switch keyCode {
        case 0: VolumeMonitor.shared.step(by: 1.0 / 16.0)
        case 1: VolumeMonitor.shared.step(by: -1.0 / 16.0)
        default: VolumeMonitor.shared.toggleMute()
        }
    }
    return true
}

/// Cmd+Tab and the keys used while the switcher is open.
/// Returns true when the key must be swallowed.
private func handleKey(_ event: CGEvent, isDown: Bool) -> Bool {
    let switcher = WindowSwitcher.shared
    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
    let flags = event.flags

    let commandOnly = flags.contains(.maskCommand)
        && !flags.contains(.maskControl) && !flags.contains(.maskAlternate)
    if keyCode == KeyCode.tab && commandOnly && Prefs.switcherEnabled {
        if isDown { switcher.step(backwards: flags.contains(.maskShift)) }
        return true
    }

    guard switcher.isActive else { return false }
    switch keyCode {
    case KeyCode.escape:
        if isDown { switcher.cancel() }
        return true
    case KeyCode.left:
        if isDown { switcher.step(backwards: true) }
        return true
    case KeyCode.right:
        if isDown { switcher.step(backwards: false) }
        return true
    case KeyCode.returnKey:
        if isDown { switcher.commit() }
        return true
    default:
        return false
    }
}

/// Called by macOS for every event we listen to (on the main thread).
private let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    let pass = Unmanaged.passUnretained(event)

    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        // macOS turns off a tap it considers too slow: turn it back on.
        if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
        return pass

    case .scrollWheel:
        // Trackpad (and Magic Mouse) = "continuous", pixel-precise scrolling.
        // Classic mouse wheel = scrolling in notches.
        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        let shouldInvert = Prefs.scrollEnabled
            && (isContinuous ? Prefs.invertTrackpad : Prefs.invertMouse)
        if shouldInvert { reverse(event, horizontal: Prefs.invertHorizontal) }
        return pass

    case .keyDown, .keyUp:
        return handleKey(event, isDown: type == .keyDown) ? nil : pass

    case .flagsChanged:
        // Releasing Cmd validates the window picked in the switcher.
        if WindowSwitcher.shared.isActive && !event.flags.contains(.maskCommand) {
            WindowSwitcher.shared.commit()
        }
        return pass

    default:
        if type.rawValue == systemDefinedType {
            return handleMediaKey(event) ? nil : pass
        }
        return pass
    }
}

enum EventTap {
    static var isRunning: Bool { eventTap != nil }

    /// Does the app have the Accessibility permission?
    static func hasPermission(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Starts listening. Returns false if the permission is missing.
    @discardableResult
    static func start() -> Bool {
        if eventTap != nil { return true }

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

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        return true
    }
}
