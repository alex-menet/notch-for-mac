import Cocoa

// ─────────────────────────────────────────────────────────────────────────────
// Le cœur de l'appli : une « event tap ».
//
// macOS permet à une appli autorisée (Accessibilité) d'intercepter les
// événements souris AVANT qu'ils n'arrivent aux autres applis. On écoute
// uniquement les événements de défilement (scrollWheel), on inverse le signe
// des valeurs de déplacement si besoin, et on laisse passer l'événement.
//
// Rien n'est enregistré, rien n'est envoyé nulle part : l'appli n'a aucun
// accès réseau. Elle ne voit QUE les défilements, pas le clavier ni les clics.
// ─────────────────────────────────────────────────────────────────────────────

/// Réglages, gardés en mémoire pour être lus très vite à chaque défilement,
/// et sauvegardés dans les préférences macOS (UserDefaults).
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

/// Référence vers l'event tap, pour pouvoir la réactiver si macOS la coupe.
private var eventTap: CFMachPort?

/// Inverse le sens d'un événement de défilement.
/// Axe 1 = vertical, axe 2 = horizontal.
private func reverse(_ event: CGEvent, horizontal: Bool) {
    // On lit toutes les valeurs AVANT d'écrire : modifier un champ peut
    // amener macOS à recalculer les autres.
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

/// Appelée par macOS pour chaque événement de défilement.
private let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    // macOS désactive une event tap jugée trop lente : on la relance.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
        return Unmanaged.passUnretained(event)
    }

    guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }

    // Trackpad (et Magic Mouse) = défilement « continu » (au pixel près).
    // Molette classique = défilement par crans.
    let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
    let shouldInvert = isContinuous ? Prefs.invertTrackpad : Prefs.invertMouse

    if shouldInvert {
        reverse(event, horizontal: Prefs.invertHorizontal)
    }
    return Unmanaged.passUnretained(event)
}

enum ScrollInverter {
    static var isRunning: Bool { eventTap != nil }

    /// L'appli a-t-elle l'autorisation Accessibilité ?
    static func hasPermission(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Démarre l'interception. Renvoie false si l'autorisation manque.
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
