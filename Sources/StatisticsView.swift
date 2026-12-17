import SwiftUI
import Charts

// ─────────────────────────────────────────────────────────────────────────────
// "Statistics" page of the settings window: live values and history charts
// (temperatures, processor, memory, battery, fans). History is kept for a week
// in ~/Library/Application Support/Notch for Mac/history.json.
// ─────────────────────────────────────────────────────────────────────────────

struct StatisticsPane: View {
    enum Metric: String, CaseIterable, Identifiable {
        case temperature = "Temperatures"
        case cpu = "Processor"
        case memory = "Memory"
        case battery = "Battery"
        case fan = "Fans"
        var id: String { rawValue }
    }

    enum Period: String, CaseIterable, Identifiable {
        case hour = "1 h", sixHours = "6 h", day = "24 h", week = "7 days"
        var id: String { rawValue }
        var seconds: TimeInterval {
            switch self {
            case .hour: return 3600
            case .sixHours: return 6 * 3600
            case .day: return 24 * 3600
            case .week: return 7 * 24 * 3600
            }
        }
    }

    /// One point of one line of the chart.
    struct Point: Identifiable {
        let date: Date
        let value: Double
        let series: String
        let id = UUID()
    }

    @ObservedObject private var stats = SystemStats.shared
    @State private var metric: Metric = .temperature
    @State private var range: Period = .hour
    @State private var showAllSensors = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                currentValues
                chartCard
                sensorList
                HStack {
                    Hint("A point is saved every 30 seconds. Temperatures come from the Mac's own sensors.")
                    Spacer()
                    Button("Clear history") { stats.clearHistory() }
                }
            }
            .padding(20)
        }
    }

    // MARK: Live values

    private var currentValues: some View {
        let s = stats.sensors
        let state = ThermalState.label
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            tile("Processor", "\((stats.cpu * 100).safeInt)%", "cpu")
            tile("Memory", stats.memoryTotal > 0 ? "\((stats.memoryUsed / stats.memoryTotal * 100).safeInt)%" : "—",
                 "memorychip")
            tile("CPU temperature", celsius(s.average(.cpu)), "thermometer.medium",
                 detail: s.hottest(.cpu).map { "hottest core \($0.safeInt)°C" })
            tile("GPU temperature", celsius(s.average(.gpu)), "cpu.fill")
            tile("Battery temperature", celsius(s.average(.battery)), "battery.75")
            tile("Battery", BatteryMonitor.shared.percent.map { "\($0)%" } ?? "—", "bolt.batteryblock")
            tile("Fans", s.fans.isEmpty ? "No fan" : s.fans.map { "\($0.rpm.safeInt) rpm" }.joined(separator: " · "),
                 "fan")
            tile("macOS heat level", state.text, "flame", warning: state.hot)
        }
    }

    private func celsius(_ value: Double?) -> String {
        value.map { String(format: "%.1f °C", $0) } ?? "—"
    }

    private func tile(_ title: String, _ value: String, _ symbol: String,
                      detail: String? = nil, warning: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(.caption).foregroundColor(.secondary)
            Text(value).font(.system(size: 17, weight: .semibold)).foregroundColor(warning ? .orange : .primary)
                .lineLimit(1).minimumScaleFactor(0.6)
            if let detail { Text(detail).font(.caption2).foregroundColor(.secondary) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }

    // MARK: Chart

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Show", selection: $metric) {
                    ForEach(Metric.allCases) { Text($0.rawValue).tag($0) }
                }
                .frame(width: 220)
                Spacer()
                Picker("Period", selection: $range) {
                    ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
            }

            let points = chartPoints
            if points.isEmpty {
                Text("Not enough data yet: come back in a few minutes.")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                StatsChart(points: points, unit: unit)
                    .frame(height: 220)
                if let summary = summary(points) {
                    Text(summary).font(.caption).foregroundColor(.secondary)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.06)))
    }

    private var unit: String {
        switch metric {
        case .temperature: return "°C"
        case .cpu, .memory, .battery: return "%"
        case .fan: return "rpm"
        }
    }

    private var chartPoints: [Point] {
        let from = Date().addingTimeInterval(-range.seconds)
        var samples = stats.history.filter { $0.date >= from }
        // Keep the chart light: at most ~400 points per line.
        let step = max(1, samples.count / 400)
        if step > 1 { samples = samples.enumerated().filter { $0.offset % step == 0 }.map(\.element) }

        var points: [Point] = []
        for s in samples {
            switch metric {
            case .temperature:
                if let v = s.cpuTemp { points.append(Point(date: s.date, value: v, series: "Processor")) }
                if let v = s.gpuTemp { points.append(Point(date: s.date, value: v, series: "Graphics")) }
                if let v = s.batteryTemp { points.append(Point(date: s.date, value: v, series: "Battery")) }
            case .cpu: points.append(Point(date: s.date, value: s.cpu, series: "Processor"))
            case .memory: points.append(Point(date: s.date, value: s.memory, series: "Memory"))
            case .battery:
                if let v = s.battery { points.append(Point(date: s.date, value: v, series: "Charge")) }
            case .fan:
                if let v = s.fan { points.append(Point(date: s.date, value: v, series: "Fan")) }
            }
        }
        // Clean data only: finite values, one point per series and date, sorted by time.
        var seen = Set<String>()
        return points
            .filter { $0.value.isFinite && $0.date.timeIntervalSince1970.isFinite }
            .sorted { $0.date < $1.date }
            .filter { seen.insert("\($0.series)|\($0.date.timeIntervalSince1970)").inserted }
    }

    /// "Processor: average 52 °C, peak 78 °C" for the period shown.
    private func summary(_ points: [Point]) -> String? {
        let bySeries = Dictionary(grouping: points, by: \.series)
        let parts = bySeries.keys.sorted().compactMap { name -> String? in
            guard let values = bySeries[name]?.map(\.value), !values.isEmpty else { return nil }
            let average = values.reduce(0, +) / Double(values.count)
            return "\(name): average \(average.safeInt) \(unit), peak \((values.max() ?? 0).safeInt) \(unit)"
        }
        return parts.isEmpty ? nil : parts.joined(separator: "   ·   ")
    }

    // MARK: Every sensor

    private var sensorList: some View {
        DisclosureGroup("All sensors (\(stats.sensors.readings.count))", isExpanded: $showAllSensors) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(SensorReading.Group.allCases, id: \.self) { group in
                    let readings = stats.sensors.readings.filter { $0.group == group }
                    if !readings.isEmpty {
                        Text(group.rawValue).font(.caption.weight(.semibold)).padding(.top, 6)
                        ForEach(readings) { reading in
                            HStack {
                                Text(reading.name).font(.caption)
                                Spacer()
                                Text(String(format: "%.1f °C", reading.celsius)).font(.caption).monospacedDigit()
                            }
                        }
                    }
                }
                if stats.sensors.readings.isEmpty {
                    Hint("No temperature sensor could be read on this Mac.")
                }
            }
            .padding(.top, 4)
        }
    }
}

/// The history chart, kept apart and simple: straight lines and an explicit time range,
/// so Swift Charts never has to guess a domain from odd data.
private struct StatsChart: View {
    let points: [StatisticsPane.Point]
    let unit: String

    var body: some View {
        let dates = points.map(\.date)
        let start = dates.min() ?? Date()
        var end = dates.max() ?? Date()
        if end.timeIntervalSince(start) < 60 { end = start.addingTimeInterval(60) }

        return Chart {
            ForEach(points) { point in
                LineMark(x: .value("Time", point.date), y: .value("Value", point.value))
                    .foregroundStyle(by: .value("Series", point.series))
            }
        }
        .chartXScale(domain: start...end)
        .chartYAxisLabel(unit)
    }
}
