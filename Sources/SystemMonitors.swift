import Cocoa
import CoreAudio
import AudioToolbox
import IOKit.ps

// ─────────────────────────────────────────────────────────────────────────────
// Volume (CoreAudio) and battery (IOKit): two public Apple APIs.
// ─────────────────────────────────────────────────────────────────────────────

final class VolumeMonitor: ObservableObject {
    static let shared = VolumeMonitor()

    @Published private(set) var volume: Float = 0
    @Published private(set) var muted = false

    private var device = AudioDeviceID(kAudioObjectUnknown)
    private var started = false

    private var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)
    private var muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)
    private var defaultDeviceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    private lazy var changeListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        self?.read(showHUD: true)
    }
    private lazy var deviceListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        self?.bindToDefaultDevice()
    }

    func start() {
        guard !started else { return }
        started = true
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                            &defaultDeviceAddress, .main, deviceListener)
        bindToDefaultDevice()
    }

    /// Follows the active output (speakers, AirPods…).
    private func bindToDefaultDevice() {
        if device != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(device, &volumeAddress, .main, changeListener)
            AudioObjectRemovePropertyListenerBlock(device, &muteAddress, .main, changeListener)
        }
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                   &defaultDeviceAddress, 0, nil, &size, &id)
        device = id
        guard device != kAudioObjectUnknown else { return }
        AudioObjectAddPropertyListenerBlock(device, &volumeAddress, .main, changeListener)
        AudioObjectAddPropertyListenerBlock(device, &muteAddress, .main, changeListener)
        read(showHUD: false)
    }

    private func read(showHUD: Bool) {
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        if AudioObjectHasProperty(device, &volumeAddress),
           AudioObjectGetPropertyData(device, &volumeAddress, 0, nil, &size, &value) == noErr {
            volume = value
        }
        var mute = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectHasProperty(device, &muteAddress),
           AudioObjectGetPropertyData(device, &muteAddress, 0, nil, &size, &mute) == noErr {
            muted = mute != 0
        }
        if showHUD && Prefs.showVolumeHUD {
            NotchModel.shared.show(.volume(level: volume, muted: muted), seconds: 1.6)
        }
    }

    // MARK: - Changing the volume

    func set(_ newValue: Float) {
        var value = Float32(min(max(newValue, 0), 1))
        let size = UInt32(MemoryLayout<Float32>.size)
        AudioObjectSetPropertyData(device, &volumeAddress, 0, nil, size, &value)
        if muted && value > 0 { setMuted(false) }
    }

    func step(by delta: Float) {
        set(volume + delta)
        read(showHUD: true) // show it even when already at the maximum
    }

    func toggleMute() {
        setMuted(!muted)
        read(showHUD: true)
    }

    private func setMuted(_ flag: Bool) {
        var value = UInt32(flag ? 1 : 0)
        let size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectSetPropertyData(device, &muteAddress, 0, nil, size, &value)
    }
}

final class BatteryMonitor: ObservableObject {
    static let shared = BatteryMonitor()

    @Published private(set) var percent: Int?
    @Published private(set) var charging = false
    @Published private(set) var pluggedIn = false

    private var runLoopSource: CFRunLoopSource?

    func start() {
        read(notify: false)
        // macOS tells us right away when the charger is plugged in or out.
        if let source = IOPSNotificationCreateRunLoopSource({ _ in
            DispatchQueue.main.async { BatteryMonitor.shared.read(notify: true) }
        }, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
    }

    func read(notify: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }

        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(info, source)?
                    .takeUnretainedValue() as? [String: Any],
                  (desc["Type"] as? String) == "InternalBattery" else { continue }

            let wasPluggedIn = pluggedIn
            let current = desc["Current Capacity"] as? Int ?? 0
            let capacity = desc["Max Capacity"] as? Int ?? 100
            percent = capacity > 0 ? Int((Double(current) / Double(capacity) * 100).rounded()) : current
            charging = desc["Is Charging"] as? Bool ?? false
            pluggedIn = (desc["Power Source State"] as? String) == "AC Power"

            if notify && pluggedIn && !wasPluggedIn && Prefs.showChargingHUD {
                NotchModel.shared.show(.battery(percent: percent ?? 0, charging: true), seconds: 2.5)
            }
            return
        }
        percent = nil // desktop Mac: no battery
    }
}
