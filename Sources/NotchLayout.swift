import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
// Customizable notch pages.
//
// The open notch shows tabs. Each tab is a page with three columns (left,
// middle, right), and each column holds a list of widgets, in order. Tabs can
// be added, renamed, given an icon, reordered and removed. Everything is edited
// by drag and drop in Settings → Layout and saved as JSON in the settings.
// (The Shelf tab, for dropped files, is separate and can be turned off.)
// ─────────────────────────────────────────────────────────────────────────────

/// Everything that can be placed in the notch.
enum NotchWidget: String, Codable, CaseIterable, Identifiable {
    case nowPlaying, volume, ai, notifications, clock, calendar, weather, timer, system
    case quickSettings, activityChart, battery

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nowPlaying: return "Now playing"
        case .volume: return "Volume"
        case .ai: return "AI usage"
        case .notifications: return "Notifications"
        case .clock: return "Date & time"
        case .calendar: return "Next event"
        case .weather: return "Weather"
        case .timer: return "Pomodoro timer"
        case .system: return "CPU, memory & temperature"
        case .quickSettings: return "Quick settings"
        case .activityChart: return "Activity chart"
        case .battery: return "Battery"
        }
    }

    var symbol: String {
        switch self {
        case .nowPlaying: return "music.note"
        case .volume: return "speaker.wave.2.fill"
        case .ai: return "sparkles"
        case .notifications: return "bell.badge.fill"
        case .clock: return "clock"
        case .calendar: return "calendar"
        case .weather: return "cloud.sun.fill"
        case .timer: return "timer"
        case .system: return "cpu"
        case .quickSettings: return "switch.2"
        case .activityChart: return "chart.xyaxis.line"
        case .battery: return "battery.75"
        }
    }
}

enum NotchColumn: Int, Codable, CaseIterable, Identifiable {
    case left, middle, right
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .left: return "Left"
        case .middle: return "Middle"
        case .right: return "Right"
        }
    }
}

/// One tab of the open notch.
struct NotchPageConfig: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var symbol: String
    var columns: [[NotchWidget]]

    func widgets(_ column: NotchColumn) -> [NotchWidget] {
        columns.indices.contains(column.rawValue) ? columns[column.rawValue] : []
    }

    var placed: Set<NotchWidget> { Set(columns.flatMap { $0 }) }

    mutating func remove(_ widget: NotchWidget) {
        columns = columns.map { $0.filter { $0 != widget } }
    }

    /// Moves (or adds) a widget to a column, before `before` if given, else at the end.
    mutating func place(_ widget: NotchWidget, column: NotchColumn, before: NotchWidget? = nil) {
        if widget == before { return }
        remove(widget)
        while columns.count < NotchColumn.allCases.count { columns.append([]) }
        var list = columns[column.rawValue]
        if let before, let index = list.firstIndex(of: before) {
            list.insert(widget, at: index)
        } else {
            list.append(widget)
        }
        columns[column.rawValue] = list
    }
}

/// Icons offered for tabs.
let notchTabSymbols = ["house.fill", "square.grid.2x2.fill", "gauge.with.dots.needle.67percent", "music.note",
                       "sparkles", "calendar", "cloud.sun.fill", "timer", "chart.xyaxis.line", "switch.2",
                       "star.fill", "heart.fill", "bolt.fill", "leaf.fill", "gamecontroller.fill", "briefcase.fill"]

struct NotchLayoutConfig: Codable, Equatable {
    var pages: [NotchPageConfig]

    static let standard = NotchLayoutConfig(pages: [
        NotchPageConfig(id: "home", name: "Home", symbol: "house.fill",
                        columns: [[.nowPlaying], [], [.volume, .ai, .notifications]]),
        NotchPageConfig(id: "tools", name: "Tools", symbol: "square.grid.2x2.fill",
                        columns: [[.clock, .calendar, .weather], [.timer], [.system]]),
    ])

    func page(_ id: String) -> NotchPageConfig? { pages.first { $0.id == id } }

    mutating func update(_ id: String, _ change: (inout NotchPageConfig) -> Void) {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return }
        change(&pages[index])
    }
}

/// Loads and saves the layout. Shared by the notch and the editor.
final class NotchLayoutStore: ObservableObject {
    static let shared = NotchLayoutStore()
    private let key = "notchLayout.v2"
    static let maxPages = 6

    @Published var config: NotchLayoutConfig {
        didSet { save() }
    }

    private init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode(NotchLayoutConfig.self, from: data), !saved.pages.isEmpty {
            config = saved
        } else if let old = defaults.data(forKey: "notchLayout"),
                  let legacy = try? JSONDecoder().decode([String: [String: [[NotchWidget]]]].self, from: old),
                  let pages = legacy["pages"] {
            // First version: fixed Home and Tools pages.
            var migrated = NotchLayoutConfig.standard
            for index in migrated.pages.indices {
                if let columns = pages[migrated.pages[index].id] { migrated.pages[index].columns = columns }
            }
            config = migrated
        } else {
            config = .standard
        }
    }

    func reset() { config = .standard }

    @discardableResult
    func addPage() -> String? {
        guard config.pages.count < Self.maxPages else { return nil }
        let id = UUID().uuidString
        config.pages.append(NotchPageConfig(id: id, name: "Tab \(config.pages.count + 1)",
                                            symbol: "star.fill", columns: [[], [], []]))
        return id
    }

    func removePage(_ id: String) {
        guard config.pages.count > 1 else { return }
        config.pages.removeAll { $0.id == id }
    }

    func movePage(_ id: String, by offset: Int) {
        guard let index = config.pages.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard config.pages.indices.contains(target) else { return }
        config.pages.swapAt(index, target)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

// MARK: - A page of the open notch

struct NotchPageView: View {
    private struct Entry: Identifiable {
        let column: NotchColumn
        let widgets: [NotchWidget]
        var id: Int { column.rawValue }
    }

    let pageID: String
    let accent: Color
    @ObservedObject private var store = NotchLayoutStore.shared

    var body: some View {
        let page = store.config.page(pageID) ?? store.config.pages.first
        let columns = NotchColumn.allCases
            .map { Entry(column: $0, widgets: page?.widgets($0) ?? []) }
            .filter { !$0.widgets.isEmpty }
        // The first column is wide; if it is empty, the last one takes the free space.
        let wide = columns.contains(where: { $0.column == .left }) ? NotchColumn.left : columns.last?.column

        if columns.isEmpty {
            Text("This tab is empty. Add items in Settings → Layout.")
                .font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(columns.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 {
                        Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(entry.widgets) { widget in
                            NotchWidgetView(widget: widget, accent: accent)
                        }
                    }
                    .frame(maxWidth: entry.column == wide ? .infinity : nil, alignment: .topLeading)
                    .frame(width: entry.column == wide ? nil : (entry.column == .middle ? 140 : 200))
                    .clipped()
                }
            }
            .font(.system(size: 11))
        }
    }
}

/// One widget, as drawn in the notch.
struct NotchWidgetView: View {
    let widget: NotchWidget
    let accent: Color
    @AppStorage(Keys.aiEnabled) private var aiEnabled = true
    @AppStorage(Keys.notificationsEnabled) private var notificationsEnabled = false
    @AppStorage(Keys.calendarEnabled) private var calendarEnabled = true
    @AppStorage(Keys.weatherEnabled) private var weatherEnabled = true
    @AppStorage(Keys.statsEnabled) private var statsEnabled = true

    var body: some View {
        switch widget {
        case .nowPlaying: NowPlayingCard(accent: accent)
        case .volume: VolumeWidget(accent: accent)
        case .ai: if aiEnabled { AIWidget(accent: accent) }
        case .notifications: if notificationsEnabled { NotificationsWidget() }
        case .clock: ClockWidget()
        case .calendar: if calendarEnabled { CalendarWidget(accent: accent) }
        case .weather: if weatherEnabled { WeatherWidget() }
        case .timer: TimerWidget(accent: accent)
        case .system: if statsEnabled { SystemWidget(accent: accent) }
        case .quickSettings: QuickSettingsWidget(accent: accent)
        case .activityChart: if statsEnabled { ActivityChartWidget() }
        case .battery: BatteryWidget(accent: accent)
        }
    }
}

// MARK: - Widgets

private func sectionTitle(_ text: String) -> some View {
    Text(text).font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.45))
}

private func smallButton(_ symbol: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
            .frame(width: 22, height: 22).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
}

struct VolumeWidget: View {
    let accent: Color
    @ObservedObject private var volume = VolumeMonitor.shared

    var body: some View {
        HStack(spacing: 8) {
            Button { volume.toggleMute() } label: {
                Image(systemName: volume.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundColor(.white.opacity(0.85)).frame(width: 18)
            }
            .buttonStyle(.plain)
            Slider(value: Binding(get: { Double(volume.volume) },
                                  set: { volume.set(Float($0)) }), in: 0...1)
                .tint(accent)
                .controlSize(.small)
        }
    }
}

struct AIWidget: View {
    let accent: Color
    @ObservedObject private var ai = AIMonitor.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            sectionTitle("AI")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles").foregroundColor(accent).frame(width: 18)
                        Text("Claude Code today").foregroundColor(.white.opacity(0.8))
                        Spacer(minLength: 0)
                        Text(Format.tokens(ai.today.total)).foregroundColor(.white).fontWeight(.semibold)
                    }
                    if let start = ai.sessionStart {
                        HStack(spacing: 6) {
                            Image(systemName: ai.claudeCodeWorking ? "bolt.fill" : "pause.fill")
                                .foregroundColor(.white.opacity(0.6)).frame(width: 18)
                            Text(ai.claudeCodeWorking ? "Working for" : "Session")
                                .foregroundColor(.white.opacity(0.8))
                            Spacer(minLength: 0)
                            Text(Format.clock(context.date.timeIntervalSince(start))).foregroundColor(.white)
                        }
                    }
                    ForEach(ai.running.filter { $0.name != "Claude Code" }.prefix(2)) { tool in
                        HStack(spacing: 6) {
                            Group {
                                if let icon = tool.icon { Image(nsImage: icon).resizable() }
                                else { Image(systemName: "terminal").foregroundColor(.white.opacity(0.7)) }
                            }
                            .frame(width: 16, height: 16).frame(width: 18)
                            Text(tool.name).foregroundColor(.white.opacity(0.8)).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(Format.duration(context.date.timeIntervalSince(tool.since))).foregroundColor(.white)
                        }
                    }
                }
                .font(.system(size: 11).monospacedDigit())
            }
        }
    }
}

struct NotificationsWidget: View {
    @ObservedObject private var badges = BadgeMonitor.shared
    @ObservedObject private var model = NotchModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionTitle("NOTIFICATIONS")
            if badges.badges.isEmpty && model.recentToasts.isEmpty {
                Text("No new notifications").font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
            } else {
                ForEach(model.recentToasts.prefix(1)) { toast in
                    row(icon: toast.icon, title: toast.title, detail: toast.body, url: toast.appURL)
                }
                ForEach(badges.badges.prefix(model.recentToasts.isEmpty ? 2 : 1)) { badge in
                    row(icon: badge.icon, title: badge.name, detail: nil, url: badge.appURL, badge: badge.label)
                }
            }
        }
    }

    private func row(icon: NSImage?, title: String, detail: String?, url: URL?, badge: String? = nil) -> some View {
        HStack(spacing: 7) {
            if let icon { Image(nsImage: icon).resizable().frame(width: 18, height: 18) }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                if let detail {
                    Text(detail).font(.system(size: 10)).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let badge {
                Text(badge).font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(Color.red))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let url { NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
        }
    }
}

struct ClockWidget: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 0) {
                Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                Text(context.date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11)).foregroundColor(.white.opacity(0.6))
            }
        }
    }
}

struct CalendarWidget: View {
    let accent: Color
    @ObservedObject private var calendar = CalendarMonitor.shared

    var body: some View {
        if let event = calendar.next {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: event.color ?? .systemBlue))
                    .frame(width: 3, height: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text(event.title).foregroundColor(.white).lineLimit(1)
                    Text(event.isAllDay ? "All day"
                         : event.start <= Date() ? "Now, until \(event.end.formatted(date: .omitted, time: .shortened))"
                         : event.start.formatted(.relative(presentation: .named)))
                        .foregroundColor(.white.opacity(0.6)).lineLimit(1)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { calendar.openCalendar() }
        } else if !calendar.authorized {
            Button("Connect calendar") { calendar.requestAccess() }
                .buttonStyle(.plain).foregroundColor(accent)
        } else {
            Label("Nothing in the next 24 h", systemImage: "calendar")
                .foregroundColor(.white.opacity(0.6))
        }
    }
}

struct WeatherWidget: View {
    @ObservedObject private var weather = WeatherMonitor.shared

    var body: some View {
        if let w = weather.weather {
            HStack(spacing: 6) {
                Image(systemName: w.symbol).symbolRenderingMode(.multicolor).font(.system(size: 16))
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(w.temperature.safeInt)° · \(w.summary)").foregroundColor(.white).lineLimit(1)
                    Text("\(w.place) · \(w.low.safeInt)° / \(w.high.safeInt)°")
                        .foregroundColor(.white.opacity(0.6)).lineLimit(1)
                }
            }
        } else if let problem = weather.problem {
            Text(problem).foregroundColor(.white.opacity(0.5)).lineLimit(2)
        }
    }
}

struct TimerWidget: View {
    let accent: Color
    @ObservedObject private var timer = FocusTimer.shared
    @AppStorage(Keys.pomodoroFocusMinutes) private var focusMinutes = 25.0
    @AppStorage(Keys.pomodoroBreakMinutes) private var breakMinutes = 5.0
    @State private var editing = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Text(editing ? "TIMER SETTINGS" : timer.phase.rawValue.uppercased())
                    .font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.45))
                Button { editing.toggle() } label: {
                    Image(systemName: editing ? "checkmark.circle.fill" : "slider.horizontal.3")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(editing ? accent : .white.opacity(0.5))
                        .frame(width: 18, height: 16).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(editing ? "Done" : "Change the durations")
            }
            if editing { settings } else { ring }
        }
        .frame(maxWidth: .infinity)
    }

    private var ring: some View {
        VStack(spacing: 6) {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let remaining = timer.remaining(at: context.date)
                ZStack {
                    Circle().stroke(Color.white.opacity(0.12), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: CGFloat(timer.phaseLength > 0 ? remaining / timer.phaseLength : 0))
                        .stroke(accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(Format.clock(remaining))
                        .font(.system(size: 15, weight: .semibold).monospacedDigit()).foregroundColor(.white)
                }
                .frame(width: 66, height: 66)
            }
            HStack(spacing: 14) {
                smallButton(timer.isRunning ? "pause.fill" : "play.fill") { timer.startOrPause() }
                smallButton("arrow.counterclockwise") { timer.reset() }
                smallButton("forward.end.fill") { timer.skip() }
            }
        }
    }

    private var settings: some View {
        VStack(spacing: 8) {
            stepper("Focus", value: $focusMinutes, range: 5...120, step: 5)
            stepper("Break", value: $breakMinutes, range: 1...60, step: 1)
            HStack(spacing: 6) {
                preset("25/5", 25, 5)
                preset("50/10", 50, 10)
                preset("90/15", 90, 15)
            }
            Text("Applies from the next start or reset.")
                .font(.system(size: 9)).foregroundColor(.white.opacity(0.45))
                .multilineTextAlignment(.center)
        }
    }

    private func stepper(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundColor(.white.opacity(0.7)).frame(width: 36, alignment: .leading)
            smallButton("minus") { value.wrappedValue = max(range.lowerBound, value.wrappedValue - step) }
            Text("\(value.wrappedValue.safeInt) min").foregroundColor(.white).monospacedDigit()
                .frame(width: 46)
            smallButton("plus") { value.wrappedValue = min(range.upperBound, value.wrappedValue + step) }
        }
    }

    private func preset(_ label: String, _ focus: Double, _ rest: Double) -> some View {
        Button {
            focusMinutes = focus
            breakMinutes = rest
        } label: {
            Text(label).font(.system(size: 10, weight: .semibold))
                .foregroundColor(focusMinutes == focus && breakMinutes == rest ? .black : .white)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(focusMinutes == focus && breakMinutes == rest ? accent : Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
    }
}

struct SystemWidget: View {
    let accent: Color
    @ObservedObject private var stats = SystemStats.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            gauge("CPU", value: stats.cpu, detail: "\((stats.cpu * 100).safeInt)%")
            gauge("Memory", value: stats.memoryTotal > 0 ? stats.memoryUsed / stats.memoryTotal : 0,
                  detail: String(format: "%.1f / %.0f GB", stats.memoryUsed / 1_073_741_824,
                                 stats.memoryTotal / 1_073_741_824))
            let state = ThermalState.label
            HStack(spacing: 5) {
                Image(systemName: "thermometer.medium").foregroundColor(state.hot ? .orange : .white.opacity(0.7))
                if let t = stats.temperature, t.isFinite {
                    Text("CPU \(t.safeInt)°C").foregroundColor(.white)
                } else {
                    Text(state.text).foregroundColor(state.hot ? .orange : .white.opacity(0.6))
                }
                if let fan = stats.sensors.fans.first {
                    Image(systemName: "fan").foregroundColor(.white.opacity(0.7))
                    Text("\(fan.rpm.safeInt)").foregroundColor(.white).monospacedDigit()
                }
            }
            .lineLimit(1)
        }
    }

    private func gauge(_ title: String, value: Double, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).foregroundColor(.white.opacity(0.7))
                Spacer()
                Text(detail).foregroundColor(.white).monospacedDigit()
            }
            LevelBar(value: value.isFinite ? value : 0, color: value > 0.85 ? .orange : accent).frame(height: 4)
        }
    }
}

/// Switches for the main features, right in the notch.
struct QuickSettingsWidget: View {
    let accent: Color
    @AppStorage(Keys.showMusicActivity) private var music = true
    @AppStorage(Keys.switcherEnabled) private var switcher = true
    @AppStorage(Keys.dockPreviewsEnabled) private var dock = true
    @AppStorage(Keys.scrollEnabled) private var scroll = true
    @AppStorage(Keys.notificationsEnabled) private var notifications = false
    @AppStorage(Keys.aiWings) private var aiWings = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionTitle("QUICK SETTINGS")
            toggle("Music in the notch", "music.note", $music)
            toggle("Cmd+Tab previews", "rectangle.on.rectangle", $switcher)
            toggle("Dock previews", "dock.rectangle", $dock)
            toggle("Reverse scrolling", "arrow.up.arrow.down", $scroll)
            toggle("Notifications", "bell.fill", $notifications)
            toggle("AI next to the notch", "sparkles", $aiWings)
        }
    }

    private func toggle(_ title: String, _ symbol: String, _ value: Binding<Bool>) -> some View {
        Button { value.wrappedValue.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).frame(width: 16).foregroundColor(.white.opacity(0.7))
                Text(title).foregroundColor(.white.opacity(0.85)).lineLimit(1)
                Spacer(minLength: 4)
                Capsule().fill(value.wrappedValue ? accent : Color.white.opacity(0.18))
                    .frame(width: 22, height: 12)
                    .overlay(Circle().fill(Color.white).frame(width: 9)
                        .offset(x: value.wrappedValue ? 5 : -5))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Processor use and temperature over the last hour.
struct ActivityChartWidget: View {
    @ObservedObject private var stats = SystemStats.shared

    var body: some View {
        let from = Date().addingTimeInterval(-3600)
        let samples = stats.history.filter { $0.date >= from }.sorted { $0.date < $1.date }
        let cpu = samples.map { LineChart.Point(date: $0.date, value: $0.cpu) }.filter { $0.value.isFinite }
        let temp = samples.compactMap { s in s.cpuTemp.map { LineChart.Point(date: s.date, value: $0) } }
            .filter { $0.value.isFinite }
        VStack(alignment: .leading, spacing: 4) {
            sectionTitle("LAST HOUR")
            if cpu.count < 2 {
                Text("Collecting data…").foregroundColor(.white.opacity(0.5))
            } else {
                Sparkline(points: cpu, color: .blue, start: from, end: Date()).frame(height: 30)
                Sparkline(points: temp, color: .orange, start: from, end: Date()).frame(height: 30)
                HStack(spacing: 10) {
                    Label("CPU \((cpu.last?.value ?? 0).safeInt)%", systemImage: "circle.fill")
                        .foregroundColor(.blue)
                    if let t = temp.last {
                        Label("\(t.value.safeInt)°C", systemImage: "circle.fill").foregroundColor(.orange)
                    }
                }
                .font(.system(size: 9))
                .labelStyle(.titleAndIcon)
            }
        }
    }
}

/// A tiny line with no axes.
struct Sparkline: View {
    let points: [LineChart.Point]
    let color: Color
    let start: Date
    let end: Date

    var body: some View {
        GeometryReader { geo in
            let values = points.map(\.value)
            let low = values.min() ?? 0
            let high = max((values.max() ?? 1), low + 1)
            let span = max(end.timeIntervalSince(start), 60)
            Path { p in
                var first = true
                for point in points {
                    let x = geo.size.width * CGFloat(min(max(point.date.timeIntervalSince(start) / span, 0), 1))
                    let y = geo.size.height * CGFloat(1 - (point.value - low) / (high - low))
                    guard x.isFinite, y.isFinite else { continue }
                    if first { p.move(to: CGPoint(x: x, y: y)); first = false } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}

struct BatteryWidget: View {
    let accent: Color
    @ObservedObject private var battery = BatteryMonitor.shared
    @ObservedObject private var stats = SystemStats.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionTitle("BATTERY")
            if let percent = battery.percent {
                HStack(spacing: 6) {
                    Image(systemName: battery.charging ? "battery.100.bolt" : "battery.75")
                        .foregroundColor(percent <= 20 && !battery.charging ? .red : .white)
                    Text("\(percent)%").font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                    Text(battery.charging ? "charging" : battery.pluggedIn ? "plugged in" : "on battery")
                        .foregroundColor(.white.opacity(0.6))
                }
                LevelBar(value: Double(percent) / 100, color: percent <= 20 ? .red : accent).frame(height: 4)
                if let t = stats.sensors.average(.battery), t.isFinite {
                    Text("\(t.safeInt)°C").foregroundColor(.white.opacity(0.6))
                }
            } else {
                Text("No battery").foregroundColor(.white.opacity(0.5))
            }
        }
    }
}

// MARK: - Settings → Layout (drag and drop editor)

struct LayoutPane: View {
    @ObservedObject private var store = NotchLayoutStore.shared
    @AppStorage(Keys.accent) private var accentRaw = AccentChoice.white.rawValue
    @State private var pageID = NotchLayoutConfig.standard.pages[0].id
    @State private var confirmDelete = false

    private var page: NotchPageConfig? {
        store.config.page(pageID) ?? store.config.pages.first
    }

    var body: some View {
        let accent = AccentChoice.from(accentRaw).color
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                tabBar
                if let page {
                    tabSettings(page)

                    Hint("Drag items into a column of the notch, or onto another item to put it before it. Drag an item back to \"Available\" (or click ✕) to remove it from this tab.")

                    HStack(alignment: .top, spacing: 10) {
                        ForEach(NotchColumn.allCases) { column in
                            columnEditor(column, page: page)
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 22).fill(Color.black))

                    available(page)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Preview").font(.headline)
                        NotchPageView(pageID: page.id, accent: accent)
                            .padding(.horizontal, 22).padding(.vertical, 14)
                            .frame(width: 560, height: 170, alignment: .topLeading)
                            .background(RoundedRectangle(cornerRadius: 24).fill(Color.black))
                            .environment(\.colorScheme, .dark)
                            .allowsHitTesting(false)
                    }
                }
                HStack {
                    Hint("Each column has room for about two or three items. Items turned off in their own settings (AI, notifications, calendar, weather, statistics) stay hidden.")
                    Spacer()
                    Button("Reset all tabs") {
                        store.reset()
                        pageID = store.config.pages[0].id
                    }
                }
            }
            .padding(20)
        }
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(store.config.pages) { tab in
                Button { pageID = tab.id } label: {
                    Label(tab.name, systemImage: tab.symbol)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .foregroundColor(tab.id == page?.id ? .white : .primary)
                        .background(Capsule().fill(tab.id == page?.id ? Color.accentColor : Color.secondary.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
            Button {
                if let id = store.addPage() { pageID = id }
            } label: {
                Label("Add tab", systemImage: "plus")
            }
            .disabled(store.config.pages.count >= NotchLayoutStore.maxPages)
            Spacer()
        }
    }

    private func tabSettings(_ page: NotchPageConfig) -> some View {
        HStack(spacing: 10) {
            TextField("Name", text: Binding(
                get: { page.name },
                set: { newName in store.config.update(page.id) { $0.name = String(newName.prefix(20)) } }))
                .textFieldStyle(.roundedBorder)
                .frame(width: 160)
            Menu {
                ForEach(notchTabSymbols, id: \.self) { symbol in
                    Button { store.config.update(page.id) { $0.symbol = symbol } } label: {
                        Label(symbol, systemImage: symbol)
                    }
                }
            } label: {
                Image(systemName: page.symbol)
            }
            .frame(width: 60)
            .help("Icon")
            Button { store.movePage(page.id, by: -1) } label: { Image(systemName: "arrow.left") }
                .help("Move left")
            Button { store.movePage(page.id, by: 1) } label: { Image(systemName: "arrow.right") }
                .help("Move right")
            Spacer()
            Button("Delete tab", role: .destructive) { confirmDelete = true }
                .disabled(store.config.pages.count <= 1)
                .confirmationDialog("Delete the tab \"\(page.name)\"?", isPresented: $confirmDelete) {
                    Button("Delete", role: .destructive) {
                        store.removePage(page.id)
                        pageID = store.config.pages[0].id
                    }
                }
        }
    }

    // MARK: Columns

    private func columnEditor(_ column: NotchColumn, page: NotchPageConfig) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(column.title.uppercased())
                .font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.5))
            ForEach(page.widgets(column)) { widget in
                chip(widget, page: page, removable: true)
                    .dropDestination(for: String.self) { items, _ in
                        for raw in items {
                            if let w = NotchWidget(rawValue: raw) {
                                store.config.update(page.id) { $0.place(w, column: column, before: widget) }
                            }
                        }
                        return true
                    }
            }
            Spacer(minLength: 30)
        }
        .padding(8)
        .frame(maxWidth: column == .left ? .infinity : 170, minHeight: 150, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.15),
                                                                 style: StrokeStyle(lineWidth: 1, dash: [4])))
        .dropDestination(for: String.self) { items, _ in
            for raw in items {
                if let w = NotchWidget(rawValue: raw) {
                    store.config.update(page.id) { $0.place(w, column: column) }
                }
            }
            return true
        }
    }

    private func available(_ page: NotchPageConfig) -> some View {
        let unused = NotchWidget.allCases.filter { !page.placed.contains($0) }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Available").font(.headline)
            FlowRow(items: unused) { widget in chip(widget, page: page, removable: false) }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.3),
                                                                            style: StrokeStyle(lineWidth: 1, dash: [4])))
                .dropDestination(for: String.self) { items, _ in
                    for raw in items {
                        if let w = NotchWidget(rawValue: raw) { store.config.update(page.id) { $0.remove(w) } }
                    }
                    return true
                }
            if unused.isEmpty {
                Text("Everything is on this tab.").font(.caption).foregroundColor(.secondary)
            }
        }
    }

    private func chip(_ widget: NotchWidget, page: NotchPageConfig, removable: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: widget.symbol).frame(width: 16)
            Text(widget.title).lineLimit(1)
            if removable {
                Spacer(minLength: 0)
                Button { store.config.update(page.id) { $0.remove(widget) } } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(.plain)
                .help("Remove from this tab")
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(.white)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(Color.accentColor.opacity(0.85)))
        .draggable(widget.rawValue) {
            Label(widget.title, systemImage: widget.symbol)
                .padding(6).background(Capsule().fill(Color.accentColor))
        }
    }
}

/// Lays out items left to right, wrapping to new lines.
struct FlowRow<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    init(items: [Item], @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.content = content
    }

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items) { content($0) }
        }
    }
}

/// A simple wrapping layout (macOS 13+ Layout protocol).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
