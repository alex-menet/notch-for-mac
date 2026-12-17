import Cocoa
import EventKit
import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
// Small tools shown in the notch: next calendar event, focus timer
// (Pomodoro), CPU / memory / sensors with their history, and a file shelf.
// ─────────────────────────────────────────────────────────────────────────────

// MARK: - Calendar

final class CalendarMonitor: ObservableObject {
    static let shared = CalendarMonitor()

    /// Plain Swift values only: nothing here points back into EventKit, so the
    /// notch can draw it at any time, even after EventKit has dropped its objects.
    struct Event: Equatable, Identifiable {
        let id: String
        let title: String
        let location: String
        let start: Date
        let end: Date
        let isAllDay: Bool
        let red: Double, green: Double, blue: Double
    }

    /// Events of the coming week that have not ended yet, in order (at most 80).
    @Published private(set) var upcoming: [Event] = []
    /// The first of them that is not an all-day event (or the first one).
    @Published private(set) var next: Event?
    @Published private(set) var authorized = false

    private var store = EKEventStore()
    private var storeWasAuthorized = false
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    func start() {
        observeStore()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func observeStore() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store,
                                                          queue: .main) { [weak self] _ in self?.refresh() }
    }

    /// Asks macOS for calendar access (shows the system prompt the first time).
    func requestAccess() {
        store.requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    func refresh() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.refresh() }
            return
        }
        let isAuthorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        if isAuthorized != authorized { authorized = isAuthorized }
        guard isAuthorized, Prefs.calendarEnabled else {
            if next != nil { next = nil }
            return
        }
        // A store created before access was granted keeps returning stale or
        // broken objects: start again with a fresh one.
        if !storeWasAuthorized {
            storeWasAuthorized = true
            store = EKEventStore()
            observeStore()
        }
        let now = Date()
        let nowSeconds = now.timeIntervalSinceReferenceDate
        let predicate = store.predicateForEvents(withStart: now,
                                                 end: now.addingTimeInterval(7 * 24 * 3600), calendars: nil)
        // Only seconds are compared here, never Dates (see `subtitle`).
        var fresh: [Event] = []
        for event in store.events(matching: predicate) {
            guard let start = event.startDate as Date?, let end = event.endDate as Date?,
                  event.status != .canceled,
                  end.timeIntervalSinceReferenceDate > nowSeconds else { continue }
            // Copy the texts into our own memory while the event is still alive.
            let title = Self.copy(event.title)
            let rgb = event.calendar?.color?.usingColorSpace(.sRGB)
            fresh.append(Event(id: Self.copy(event.eventIdentifier) + "|\(start.timeIntervalSinceReferenceDate)",
                               title: title.isEmpty ? "Event" : title,
                               location: Self.copy(event.location).replacingOccurrences(of: "\n", with: ", "),
                               start: start, end: end, isAllDay: event.isAllDay,
                               red: Double(rgb?.redComponent ?? 0.04),
                               green: Double(rgb?.greenComponent ?? 0.52),
                               blue: Double(rgb?.blueComponent ?? 1.0)))
        }
        fresh.sort { a, b in
            let da = Self.dayStart(a.start), db = Self.dayStart(b.start)
            if da != db { return da < db }
            if a.isAllDay != b.isAllDay { return a.isAllDay }
            return a.start.timeIntervalSinceReferenceDate < b.start.timeIntervalSinceReferenceDate
        }
        if fresh.count > 80 { fresh = Array(fresh.prefix(80)) }

        let first = fresh.first { !$0.isAllDay && $0.start.timeIntervalSince(now) < 24 * 3600 }
            ?? fresh.first { $0.start.timeIntervalSince(now) < 24 * 3600 }
        if fresh != upcoming { upcoming = fresh }
        if first != next { next = first }
    }

    private static func copy(_ text: String?) -> String {
        String(decoding: Array((text ?? "").utf8), as: UTF8.self)
    }

    /// Start of the day, in seconds, for grouping events by day.
    static func dayStart(_ date: Date) -> Double {
        Calendar.current.startOfDay(for: date).timeIntervalSinceReferenceDate
    }

    /// "Today", "Tomorrow", or "Saturday 19 December".
    static func dayTitle(_ date: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        let parts = cal.dateComponents([.weekday, .day, .month], from: date)
        let weekday = cal.weekdaySymbols[safe: (parts.weekday ?? 1) - 1] ?? ""
        let month = cal.monthSymbols[safe: (parts.month ?? 1) - 1] ?? ""
        return "\(weekday) \(parts.day ?? 1) \(month)"
    }

    /// "09:00 – 10:30" or "All day".
    static func timeRange(_ event: Event) -> String {
        if event.isAllDay { return "All day" }
        return clock(event.start) + " – " + clock(event.end)
    }

    static func clock(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// The line under the title ("All day", "Now, until 15:00", "In 20 min").
    /// Plain arithmetic only. Never use <= or >= between two Dates in this app:
    /// on macOS 27.2 they jump to a missing system function and crash.
    static func subtitle(for event: Event, now: Date = Date()) -> String {
        if event.isAllDay { return "All day" }
        let startIn = event.start.timeIntervalSince(now)
        if startIn <= 0 {
            return "Now, until " + clock(event.end)
        }
        let minutes = max(1, Int((startIn / 60).rounded(.up)))
        if minutes < 60 { return "In \(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "In \(hours) h" : "In \(hours) h \(rest) min"
    }

    func openCalendar() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
    }
}

// MARK: - Focus timer (Pomodoro)

final class FocusTimer: ObservableObject {
    static let shared = FocusTimer()

    enum Phase: String { case focus = "Focus", rest = "Break" }

    @Published private(set) var phase: Phase = .focus
    @Published private(set) var endDate: Date?          // set while running
    @Published private(set) var remainingWhenPaused: TimeInterval?

    private var tick: Timer?

    var isRunning: Bool { endDate != nil }
    var isActive: Bool { endDate != nil || remainingWhenPaused != nil }

    var phaseLength: TimeInterval {
        (phase == .focus ? Prefs.pomodoroFocusMinutes : Prefs.pomodoroBreakMinutes) * 60
    }

    func remaining(at date: Date = Date()) -> TimeInterval {
        if let endDate { return max(0, endDate.timeIntervalSince(date)) }
        return remainingWhenPaused ?? phaseLength
    }

    func startOrPause() {
        if let endDate {
            remainingWhenPaused = max(0, endDate.timeIntervalSinceNow)
            self.endDate = nil
            tick?.invalidate()
        } else {
            endDate = Date().addingTimeInterval(remainingWhenPaused ?? phaseLength)
            remainingWhenPaused = nil
            tick = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.check() }
        }
    }

    func reset() {
        tick?.invalidate()
        endDate = nil
        remainingWhenPaused = nil
        phase = .focus
    }

    func skip() {
        let wasRunning = isRunning
        tick?.invalidate()
        endDate = nil
        remainingWhenPaused = nil
        phase = phase == .focus ? .rest : .focus
        if wasRunning { startOrPause() }
    }

    private func check() {
        // Compare seconds, not dates: Date's <= and >= crash on some macOS 27 builds.
        guard let endDate, endDate.timeIntervalSinceNow <= 0 else { return }
        let finished = phase
        tick?.invalidate()
        self.endDate = nil
        phase = finished == .focus ? .rest : .focus
        NSSound(named: "Glass")?.play()
        let body = finished == .focus ? "Time for a \(Int(Prefs.pomodoroBreakMinutes))-minute break."
                                      : "Break is over. Ready to focus?"
        NotchModel.shared.show(.toast(Toast(icon: nil, title: "\(finished.rawValue) finished", body: body)),
                               seconds: 6)
    }
}

// MARK: - CPU, memory, sensors and their history

/// One point of the history, saved every 30 seconds.
struct StatsSample: Codable, Identifiable {
    var date: Date
    var cpu: Double              // %
    var memory: Double           // %
    var cpuTemp: Double?         // °C
    var gpuTemp: Double?         // °C
    var batteryTemp: Double?     // °C
    var battery: Double?         // %
    var fan: Double?             // RPM (first fan)
    var id: Date { date }
}

/// How macOS itself judges the heat (always available, even without sensors).
enum ThermalState {
    static var label: (text: String, hot: Bool) {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return ("Normal", false)
        case .fair: return ("Warm", false)
        case .serious: return ("Hot", true)
        case .critical: return ("Very hot", true)
        @unknown default: return ("—", false)
        }
    }
}

final class SystemStats: ObservableObject {
    static let shared = SystemStats()

    @Published private(set) var cpu: Double = 0          // 0…1
    @Published private(set) var memoryUsed: Double = 0   // bytes
    @Published private(set) var sensors = SensorSnapshot()
    @Published private(set) var history: [StatsSample] = []
    let memoryTotal = Double(ProcessInfo.processInfo.physicalMemory)

    /// Main processor temperature, °C (nil if the sensors can't be read).
    var temperature: Double? { sensors.average(.cpu) }

    private var previous: host_cpu_load_info?
    private var timer: Timer?
    private var ticks = 0
    private let sensorQueue = DispatchQueue(label: "notchformac.sensors", qos: .utility)
    private let keepFor: TimeInterval = 7 * 24 * 3600     // one week of history

    private var historyURL: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Notch for Mac", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("history.json")
    }

    func start() {
        if let data = try? Data(contentsOf: historyURL),
           let saved = try? JSONDecoder().decode([StatsSample].self, from: data) {
            history = saved.filter { $0.date > Date().addingTimeInterval(-keepFor) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.sample() }
        sample()
    }

    private func sample() {
        sampleCPU()
        sampleMemory()
        sensorQueue.async { [weak self] in
            let snapshot = Sensors.read()
            DispatchQueue.main.async {
                guard let self else { return }
                self.sensors = snapshot
                self.ticks += 1
                if self.ticks % 6 == 1 { self.record() } // every 30 s
            }
        }
    }

    private func sampleCPU() {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        if let previous {
            let user = Double(load.cpu_ticks.0 &- previous.cpu_ticks.0)
            let system = Double(load.cpu_ticks.1 &- previous.cpu_ticks.1)
            let idle = Double(load.cpu_ticks.2 &- previous.cpu_ticks.2)
            let nice = Double(load.cpu_ticks.3 &- previous.cpu_ticks.3)
            let total = user + system + idle + nice
            if total > 0 { cpu = (user + system + nice) / total }
        }
        previous = load
    }

    private func sampleMemory() {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let page = Double(vm_kernel_page_size)
        memoryUsed = Double(UInt64(vm.active_count) + UInt64(vm.wire_count)
                            + UInt64(vm.compressor_page_count)) * page
    }

    private func record() {
        let battery = BatteryMonitor.shared.percent.map { Double($0) }
        history.append(StatsSample(date: Date(), cpu: cpu * 100,
                                   memory: memoryTotal > 0 ? memoryUsed / memoryTotal * 100 : 0,
                                   cpuTemp: sensors.average(.cpu), gpuTemp: sensors.average(.gpu),
                                   batteryTemp: sensors.average(.battery), battery: battery,
                                   fan: sensors.fans.first?.rpm))
        let limit = Date().addingTimeInterval(-keepFor)
        if let first = history.first, first.date < limit { history.removeAll { $0.date < limit } }
        if ticks % 60 == 1 { save() } // every 5 minutes
    }

    func save() {
        let snapshot = history
        let url = historyURL
        sensorQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: url, options: .atomic) }
        }
    }

    /// Synchronous save, used when the app quits.
    func saveNow() {
        if let data = try? JSONEncoder().encode(history) { try? data.write(to: historyURL, options: .atomic) }
    }

    /// Points of one metric over the last `seconds`, at most `limit` points, oldest first.
    /// Plain loops over a copy of the history, no sorting (the history is already in order).
    func series(_ value: (StatsSample) -> Double?, last seconds: TimeInterval, limit: Int = 400) -> [(Date, Double)] {
        let samples = history          // a copy: nothing can change it while we read
        let from = Date().addingTimeInterval(-seconds)
        var first = samples.count
        var index = samples.count - 1
        while index >= 0 {
            if samples[index].date < from { break }
            first = index
            index -= 1
        }
        let count = samples.count - first
        guard count > 0 else { return [] }
        let step = max(1, count / max(limit, 1))
        var result: [(Date, Double)] = []
        result.reserveCapacity(count / step + 1)
        var i = first
        while i < samples.count {
            let sample = samples[i]
            if let v = value(sample), v.isFinite { result.append((sample.date, v)) }
            i += step
        }
        return result
    }

    func clearHistory() {
        history = []
        save()
    }
}

// MARK: - File shelf

/// Files dropped on the notch, kept at hand to drag them somewhere else later.
/// Only references are kept: the files themselves are not moved or copied.
final class FileShelf: ObservableObject {
    static let shared = FileShelf()

    @Published private(set) var items: [URL] = []
    private let key = "shelfItems"

    init() {
        let paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        items = paths.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func add(_ urls: [URL]) {
        for url in urls where !items.contains(url) { items.append(url) }
        save()
    }

    func remove(_ url: URL) {
        items.removeAll { $0 == url }
        save()
    }

    func clear() {
        items.removeAll()
        save()
    }

    private func save() {
        UserDefaults.standard.set(items.map(\.path), forKey: key)
    }
}
