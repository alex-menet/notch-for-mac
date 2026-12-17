import Foundation
import IOKit

// ─────────────────────────────────────────────────────────────────────────────
// Hardware sensors: real temperatures (°C) and fan speeds (RPM).
//
// Macs have many temperature sensors (processor dies, graphics, battery,
// SSD…). They are read in three ways:
//   • the HID event system (Apple silicon): every named temperature sensor;
//   • the SMC, the chip that manages power and fans: fan speeds, and the
//     processor/graphics temperatures on Intel Macs;
//   • the battery controller (AppleSmartBattery): battery temperature.
// Nothing is estimated: these are the values the Mac measures itself.
// Some of these calls are not in Apple's public headers; if one stops working
// in a future macOS, its value is simply left out.
// ─────────────────────────────────────────────────────────────────────────────

struct SensorReading: Identifiable, Hashable {
    enum Group: String, CaseIterable { case cpu = "Processor", gpu = "Graphics", battery = "Battery",
                                            storage = "Storage", other = "Other" }
    let name: String
    let group: Group
    let celsius: Double
    var id: String { "\(group.rawValue)-\(name)" }
}

struct FanReading: Identifiable, Hashable {
    let index: Int
    let rpm: Double
    var id: Int { index }
}

struct SensorSnapshot {
    var readings: [SensorReading] = []
    var fans: [FanReading] = []

    func average(_ group: SensorReading.Group) -> Double? {
        let values = readings.filter { $0.group == group }.map(\.celsius)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    func hottest(_ group: SensorReading.Group) -> Double? {
        readings.filter { $0.group == group }.map(\.celsius).max()
    }
}

enum Sensors {
    static func read() -> SensorSnapshot {
        var snapshot = SensorSnapshot()
        snapshot.readings = HIDSensors.read()

        let smc = SMC.shared
        // Intel Macs (and some Apple silicon keys) expose temperatures through the SMC.
        if !snapshot.readings.contains(where: { $0.group == .cpu }) {
            for key in ["TC0P", "TC0D", "TC0E", "TC0F", "Tp09", "Tp0T", "Tp01", "Tp05"] {
                if let t = smc?.temperature(key) {
                    snapshot.readings.append(SensorReading(name: "CPU \(key)", group: .cpu, celsius: t))
                }
            }
        }
        if !snapshot.readings.contains(where: { $0.group == .gpu }) {
            for key in ["TG0P", "TG0D", "Tg05", "Tg0D", "Tg0L", "Tg0T"] {
                if let t = smc?.temperature(key) {
                    snapshot.readings.append(SensorReading(name: "GPU \(key)", group: .gpu, celsius: t))
                }
            }
        }
        if !snapshot.readings.contains(where: { $0.group == .battery }), let t = batteryTemperature() {
            snapshot.readings.append(SensorReading(name: "Battery", group: .battery, celsius: t))
        }
        snapshot.fans = smc?.fans() ?? []
        return snapshot
    }

    /// Battery temperature from the battery controller (reported in hundredths of a degree).
    static func batteryTemperature() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let raw = IORegistryEntryCreateCFProperty(service, "Temperature" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Int, raw > 0 else { return nil }
        return Double(raw) / 100
    }
}

// MARK: - HID temperature sensors

@_silgen_name("IOHIDEventSystemClientCreate")
private func IOHIDEventSystemClientCreate(_ allocator: CFAllocator?) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventSystemClientSetMatching")
private func IOHIDEventSystemClientSetMatching(_ client: AnyObject, _ matching: CFDictionary) -> Int32
@_silgen_name("IOHIDEventSystemClientCopyServices")
private func IOHIDEventSystemClientCopyServices(_ client: AnyObject) -> Unmanaged<CFArray>?
@_silgen_name("IOHIDServiceClientCopyProperty")
private func IOHIDServiceClientCopyProperty(_ service: AnyObject, _ key: CFString) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDServiceClientCopyEvent")
private func IOHIDServiceClientCopyEvent(_ service: AnyObject, _ type: Int64, _ options: Int32, _ timestamp: Int64) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventGetFloatValue")
private func IOHIDEventGetFloatValue(_ event: AnyObject, _ field: Int32) -> Double

private enum HIDSensors {
    static let temperatureEvent: Int64 = 15            // kIOHIDEventTypeTemperature
    static let temperatureField: Int32 = 15 << 16      // its value field

    static let client: AnyObject? = {
        guard let client = IOHIDEventSystemClientCreate(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
        let matching = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary
        _ = IOHIDEventSystemClientSetMatching(client, matching)
        return client
    }()

    static func read() -> [SensorReading] {
        guard let client,
              let services = IOHIDEventSystemClientCopyServices(client)?.takeRetainedValue() as? [AnyObject]
        else { return [] }

        var readings: [SensorReading] = []
        var seen = Set<String>()
        for service in services {
            guard let event = IOHIDServiceClientCopyEvent(service, temperatureEvent, 0, 0)?.takeRetainedValue()
            else { continue }
            let value = IOHIDEventGetFloatValue(event, temperatureField)
            guard value > 5, value < 130 else { continue }
            let name = IOHIDServiceClientCopyProperty(service, "Product" as CFString)?
                .takeRetainedValue() as? String ?? "Sensor"
            guard seen.insert(name).inserted else { continue }
            readings.append(SensorReading(name: name, group: group(for: name), celsius: value))
        }
        return readings.sorted { $0.name < $1.name }
    }

    static func group(for name: String) -> SensorReading.Group {
        let n = name.lowercased()
        if n.contains("tdie") || n.contains("cpu") || n.contains("soc") { return .cpu }
        if n.contains("gpu") { return .gpu }
        if n.contains("battery") || n.contains("gas gauge") { return .battery }
        if n.contains("nand") || n.contains("ssd") { return .storage }
        return .other
    }
}

// MARK: - SMC (System Management Controller)

private struct SMCVersion {
    var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0
    var release: UInt16 = 0
}

private struct SMCPLimitData {
    var version: UInt16 = 0, length: UInt16 = 0
    var cpuPLimit: UInt32 = 0, gpuPLimit: UInt32 = 0, memPLimit: UInt32 = 0
}

private struct SMCKeyInfoData {
    var dataSize: UInt32 = 0
    var dataType: UInt32 = 0
    var dataAttributes: UInt8 = 0
}

/// Same memory layout as the SMCParamStruct the AppleSMC driver expects.
private struct SMCParamStruct {
    var key: UInt32 = 0
    var vers = SMCVersion()
    var pLimitData = SMCPLimitData()
    var keyInfo = SMCKeyInfoData()
    var padding: UInt16 = 0
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
        (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
}

final class SMC {
    /// nil when the SMC can't be opened.
    static let shared: SMC? = SMC()

    private var connection: io_connect_t = 0
    private static let handleEvent: UInt32 = 2     // kSMCHandleYPCEvent
    private static let readKeyInfo: UInt8 = 9
    private static let readBytes: UInt8 = 5

    private init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
    }

    deinit { IOServiceClose(connection) }

    private static func code(_ text: String) -> UInt32 {
        text.utf8.prefix(4).reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private func call(_ input: inout SMCParamStruct) -> SMCParamStruct? {
        var output = SMCParamStruct()
        var outputSize = MemoryLayout<SMCParamStruct>.stride
        let result = IOConnectCallStructMethod(connection, Self.handleEvent,
                                               &input, MemoryLayout<SMCParamStruct>.stride,
                                               &output, &outputSize)
        return result == kIOReturnSuccess && output.result == 0 ? output : nil
    }

    /// Raw bytes and type of a key.
    private func read(_ key: String) -> (type: String, bytes: [UInt8])? {
        var input = SMCParamStruct()
        input.key = Self.code(key)
        input.data8 = Self.readKeyInfo
        guard let info = call(&input) else { return nil }

        input.keyInfo.dataSize = info.keyInfo.dataSize
        input.data8 = Self.readBytes
        guard let output = call(&input) else { return nil }

        let size = Int(min(info.keyInfo.dataSize, 32))
        let all = withUnsafeBytes(of: output.bytes) { Array($0) }
        let typeCode = info.keyInfo.dataType
        let type = String(bytes: [24, 16, 8, 0].map { UInt8((typeCode >> $0) & 0xFF) }, encoding: .ascii) ?? ""
        return (type, Array(all.prefix(size)))
    }

    private func number(_ key: String) -> Double? {
        guard let raw = read(key), !raw.bytes.isEmpty else { return nil }
        let type = raw.type, b = raw.bytes
        switch type {
        case "sp78" where b.count >= 2:   // signed 8.8 fixed point
            return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 256
        case "fpe2" where b.count >= 2:   // unsigned 14.2 fixed point
            return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 4
        case "flt " where b.count >= 4:   // little-endian float (Apple silicon)
            return Double(Float(bitPattern: UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24))
        case "ui8 ": return Double(b[0])
        case "ui16" where b.count >= 2: return Double(UInt16(b[0]) << 8 | UInt16(b[1]))
        default: return nil
        }
    }

    func temperature(_ key: String) -> Double? {
        guard let value = number(key), value > 5, value < 130 else { return nil }
        return value
    }

    func fans() -> [FanReading] {
        let count = (number("FNum") ?? 0).safeInt
        guard count > 0 else { return [] }
        return (0..<min(count, 4)).compactMap { i in
            number("F\(i)Ac").flatMap { rpm in
                rpm.isFinite && rpm >= 0 && rpm < 20_000 ? FanReading(index: i, rpm: rpm) : nil
            }
        }
    }
}
