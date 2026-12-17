import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
// "Statistics" page of the settings window: live values and history charts
// (temperatures, processor, memory, battery, fans). History is kept for a week
// in ~/Library/Application Support/Notch for Mac/history.json.
//
// Built only from basic SwiftUI views (stacks, text, shapes): the chart is drawn
// by hand with a Path, which keeps this page simple and predictable.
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

    @ObservedObject private var stats = SystemStats.shared
    @State private var metric: Metric = .temperature
    @State private var period: Period = .hour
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
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Live values

    private var currentValues: some View {
        let s = stats.sensors
        let state = ThermalState.label
        let memory = stats.memoryTotal > 0 ? "\((stats.memoryUsed / stats.memoryTotal * 100).safeInt)%" : "—"
        let fans = s.fans.isEmpty ? "No fan" : s.fans.map { "\($0.rpm.safeInt) rpm" }.joined(separator: " · ")
        let hottest = s.hottest(.cpu).map { "hottest \($0.safeInt) °C" }
        let battery = BatteryMonitor.shared.percent.map { "\($0)%" } ?? "—"

        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                tile("Processor", "\((stats.cpu * 100).safeInt)%", "cpu")
                tile("Memory", memory, "memorychip")
                tile("CPU temperature", celsius(s.average(.cpu)), "thermometer.medium", detail: hottest)
                tile("GPU temperature", celsius(s.average(.gpu)), "cpu.fill")
            }
            HStack(spacing: 10) {
                tile("Battery temperature", celsius(s.average(.battery)), "battery.75")
                tile("Battery", battery, "bolt.fill")
                tile("Fans", fans, "fan")
                tile("macOS heat level", state.text, "flame", warning: state.hot)
            }
        }
    }

    private func celsius(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.1f", value) + " °C"
    }

    private func tile(_ title: String, _ value: String, _ symbol: String,
                      detail: String? = nil, warning: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(.caption).foregroundColor(.secondary).lineLimit(1)
            Text(value).font(.system(size: 17, weight: .semibold)).foregroundColor(warning ? .orange : .primary)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(detail ?? " ").font(.caption2).foregroundColor(.secondary).lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }

    // MARK: Chart

    private var chartCard: some View {
        let series = chartSeries
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Show", selection: $metric) {
                    ForEach(Metric.allCases) { Text($0.rawValue).tag($0) }
                }
                .frame(width: 220)
                Spacer()
                Picker("Period", selection: $period) {
                    ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)
            }

            if series.allSatisfy({ $0.points.count < 2 }) {
                Text("Not enough data yet: come back in a few minutes.")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                LineChart(series: series, unit: unit,
                          start: Date().addingTimeInterval(-period.seconds), end: Date())
                    .frame(height: 220)
                HStack(spacing: 14) {
                    ForEach(series) { line in
                        HStack(spacing: 5) {
                            Circle().fill(line.color).frame(width: 8, height: 8)
                            Text(summary(of: line)).font(.caption).foregroundColor(.secondary)
                        }
                    }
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

    private var chartSeries: [LineChart.Series] {
        let from = Date().addingTimeInterval(-period.seconds)
        var samples = stats.history.filter { $0.date >= from }.sorted { $0.date < $1.date }
        // Keep the chart light: at most ~400 points per line.
        let step = max(1, samples.count / 400)
        if step > 1 { samples = samples.enumerated().filter { $0.offset % step == 0 }.map(\.element) }

        func line(_ name: String, _ color: Color, _ value: (StatsSample) -> Double?) -> LineChart.Series {
            let points = samples.compactMap { sample -> LineChart.Point? in
                guard let v = value(sample), v.isFinite else { return nil }
                return LineChart.Point(date: sample.date, value: v)
            }
            return LineChart.Series(name: name, color: color, points: points)
        }

        let all: [LineChart.Series]
        switch metric {
        case .temperature:
            all = [line("Processor", .orange) { $0.cpuTemp },
                   line("Graphics", .purple) { $0.gpuTemp },
                   line("Battery", .green) { $0.batteryTemp }]
        case .cpu: all = [line("Processor", .blue) { $0.cpu }]
        case .memory: all = [line("Memory", .teal) { $0.memory }]
        case .battery: all = [line("Charge", .green) { $0.battery }]
        case .fan: all = [line("Fan", .gray) { $0.fan }]
        }
        return all.filter { !$0.points.isEmpty }
    }

    /// "Processor: avg 52 °C, peak 78 °C"
    private func summary(of line: LineChart.Series) -> String {
        let values = line.points.map(\.value)
        guard !values.isEmpty else { return line.name }
        let average = values.reduce(0, +) / Double(values.count)
        let peak = values.max() ?? 0
        return "\(line.name): avg \(average.safeInt) \(unit), peak \(peak.safeInt) \(unit)"
    }

    // MARK: Every sensor

    private var sensorList: some View {
        let readings = stats.sensors.readings
        return DisclosureGroup("All sensors (\(readings.count))", isExpanded: $showAllSensors) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(SensorReading.Group.allCases, id: \.rawValue) { group in
                    let inGroup = readings.filter { $0.group == group }
                    if !inGroup.isEmpty {
                        Text(group.rawValue).font(.caption.weight(.semibold)).padding(.top, 6)
                        ForEach(Array(inGroup.enumerated()), id: \.offset) { _, reading in
                            HStack {
                                Text(reading.name).font(.caption)
                                Spacer()
                                Text(celsius(reading.celsius)).font(.caption).monospacedDigit()
                            }
                        }
                    }
                }
                if readings.isEmpty {
                    Hint("No temperature sensor could be read on this Mac.")
                }
            }
            .padding(.top, 4)
        }
    }
}

/// A small hand-drawn line chart: lines, a light grid and min/max labels.
struct LineChart: View {
    struct Point {
        let date: Date
        let value: Double
    }

    struct Series: Identifiable {
        let name: String
        let color: Color
        let points: [Point]
        var id: String { name }
    }

    let series: [Series]
    let unit: String
    let start: Date
    let end: Date

    private var bounds: (low: Double, high: Double) {
        let values = series.flatMap { $0.points.map(\.value) }.filter(\.isFinite)
        var low = values.min() ?? 0
        var high = values.max() ?? 1
        if high - low < 1 { low -= 1; high += 1 }   // never divide by zero
        return (low, high)
    }

    private var span: TimeInterval { max(end.timeIntervalSince(start), 60) }

    var body: some View {
        let (low, high) = bounds
        return VStack(spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .trailing) {
                    Text("\(high.safeInt) \(unit)")
                    Spacer()
                    Text("\(((low + high) / 2).safeInt)")
                    Spacer()
                    Text("\(low.safeInt) \(unit)")
                }
                .font(.caption2).foregroundColor(.secondary)
                .frame(width: 58, alignment: .trailing)

                GeometryReader { geo in
                    ZStack {
                        grid(in: geo.size)
                        ForEach(series) { line in
                            path(for: line, in: geo.size, low: low, high: high)
                                .stroke(line.color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        }
                    }
                }
            }
            HStack {
                Text(start.formatted(date: span > 86_400 ? .abbreviated : .omitted, time: .shortened))
                Spacer()
                Text("now")
            }
            .font(.caption2).foregroundColor(.secondary)
            .padding(.leading, 64)
        }
    }

    private func grid(in size: CGSize) -> some View {
        Path { p in
            for i in 0...4 {
                let y = max(size.height, 1) * CGFloat(i) / 4
                p.move(to: CGPoint(x: 0, y: y))
                p.addLine(to: CGPoint(x: max(size.width, 1), y: y))
            }
        }
        .stroke(Color.secondary.opacity(0.15), lineWidth: 1)
    }

    private func path(for line: Series, in size: CGSize, low: Double, high: Double) -> Path {
        let w = max(size.width, 1), h = max(size.height, 1)
        var p = Path()
        var first = true
        for point in line.points {
            let t = point.date.timeIntervalSince(start) / span
            let v = (point.value - low) / (high - low)
            guard t.isFinite, v.isFinite else { continue }
            let location = CGPoint(x: w * CGFloat(min(max(t, 0), 1)),
                                   y: h * CGFloat(1 - min(max(v, 0), 1)))
            if first { p.move(to: location); first = false } else { p.addLine(to: location) }
        }
        return p
    }
}
