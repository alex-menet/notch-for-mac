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
    case quickSettings, activityChart, battery, agenda

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nowPlaying: return "Now playing"
        case .volume: return "Volume"
        case .ai: return "AI usage"
        case .notifications: return "Notifications"
        case .clock: return "Date & time"
        case .calendar: return "Next event"
        case .agenda: return "Agenda"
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
        case .agenda: return "list.bullet.rectangle"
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

/// How much room an item takes in the notch.
enum NotchItemSize: String, Codable, CaseIterable, Identifiable {
    case small, medium, large
    var id: String { rawValue }
    var letter: String {
        switch self { case .small: return "S"; case .medium: return "M"; case .large: return "L" }
    }
    var title: String { rawValue.capitalized }
    var next: NotchItemSize {
        switch self { case .small: return .medium; case .medium: return .large; case .large: return .small }
    }
    /// Zoom applied to the whole item.
    var scale: CGFloat {
        switch self { case .small: return 0.8; case .medium: return 1; case .large: return 1.35 }
    }
}

/// Draws its content zoomed by `scale` and takes the zoomed room in the layout
/// (a plain scaleEffect would draw bigger but keep the old size).
struct ScaledContent: Layout {
    var scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first, scale > 0 else { return .zero }
        let inner = ProposedViewSize(width: proposal.width.map { $0 / scale },
                                     height: proposal.height.map { $0 / scale })
        let size = view.sizeThatFits(inner)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let view = subviews.first, scale > 0 else { return }
        view.place(at: bounds.origin, anchor: .topLeading,
                   proposal: ProposedViewSize(width: bounds.width / scale, height: bounds.height / scale))
    }
}

private struct NotchItemSizeKey: EnvironmentKey {
    static let defaultValue = NotchItemSize.medium
}

extension EnvironmentValues {
    var notchItemSize: NotchItemSize {
        get { self[NotchItemSizeKey.self] }
        set { self[NotchItemSizeKey.self] = newValue }
    }
}

/// One tab of the open notch.
struct NotchPageConfig: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var symbol: String
    var columns: [[NotchWidget]]
    /// Relative widths of the left, middle and right columns (nil: the default).
    var widths: [Double]?
    /// Size of each item, by widget name (missing: medium).
    var sizes: [String: NotchItemSize]?

    static let defaultWidths: [Double] = [1.7, 1.0, 1.4]
    static let minWidth = 0.4

    func width(_ column: NotchColumn) -> Double {
        let list = widths ?? Self.defaultWidths
        let value = list.indices.contains(column.rawValue) ? list[column.rawValue] : 1
        return value.isFinite ? max(value, Self.minWidth) : 1
    }

    func size(of widget: NotchWidget) -> NotchItemSize { sizes?[widget.rawValue] ?? .medium }

    mutating func setSize(_ size: NotchItemSize, for widget: NotchWidget) {
        var all = sizes ?? [:]
        all[widget.rawValue] = size == .medium ? nil : size
        sizes = all.isEmpty ? nil : all
    }

    /// Moves `amount` of width from one column to its neighbour.
    mutating func shiftWidth(from a: NotchColumn, to b: NotchColumn, amount: Double, start: [Double]) {
        guard start.count == 3, amount.isFinite else { return }
        var list = start
        let moved = min(max(amount, -(list[b.rawValue] - Self.minWidth)), list[a.rawValue] - Self.minWidth)
        list[a.rawValue] -= moved
        list[b.rawValue] += moved
        widths = list
    }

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

        if columns.isEmpty {
            Text("This tab is empty. Add items in Settings → Layout.")
                .font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let page {
            GeometryReader { geo in
                // Each divider takes 1 px plus 14 px of space on both sides.
                let free = max(geo.size.width - CGFloat(columns.count - 1) * 29, 60)
                let total = columns.reduce(0) { $0 + page.width($1.column) }
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Array(columns.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 {
                            Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(entry.widgets) { widget in
                                let size = page.size(of: widget)
                                ScaledContent(scale: size.scale) {
                                    NotchWidgetView(widget: widget, accent: accent)
                                        .environment(\.notchItemSize, size)
                                        .scaleEffect(size.scale, anchor: .topLeading)
                                }
                            }
                        }
                        .frame(width: max(free * CGFloat(page.width(entry.column) / max(total, 0.1)), 30),
                               alignment: .topLeading)
                        .clipped()
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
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
        case .agenda: if calendarEnabled { AgendaWidget(accent: accent) }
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
    @Environment(\.notchItemSize) private var size

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 0) {
                Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                Text(context.date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11)).foregroundColor(.white.opacity(0.6))
            }
        }
    }
}

struct CalendarWidget: View {
    let accent: Color
    @ObservedObject private var calendar = CalendarMonitor.shared
    @Environment(\.notchItemSize) private var size

    var body: some View {
        if let event = calendar.next {
            let subtitle = CalendarMonitor.subtitle(for: event)
            HStack(alignment: .top, spacing: 6) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(.sRGB, red: event.red, green: event.green, blue: event.blue, opacity: 1))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: event.title).foregroundColor(.white)
                        .fontWeight(size == .large ? .semibold : .regular)
                        .lineLimit(size == .large ? 2 : 1)
                    if size == .small {
                        // Time and place on one line.
                        Text(verbatim: event.location.isEmpty ? subtitle : subtitle + " · " + event.location)
                            .foregroundColor(.white.opacity(0.6)).lineLimit(1)
                    } else {
                        Text(verbatim: subtitle).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                        if !event.location.isEmpty {
                            Label(title: { Text(verbatim: event.location).lineLimit(size == .large ? 2 : 1) },
                                  icon: { Image(systemName: "mappin.and.ellipse") })
                                .labelStyle(.titleAndIcon)
                                .foregroundColor(.white.opacity(0.6))
                        }
                        if size == .large && !event.isAllDay {
                            Text(verbatim: CalendarMonitor.timeRange(event))
                                .foregroundColor(.white.opacity(0.45)).lineLimit(1)
                        }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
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

/// Several events: today only (S), the next 3 days (M) or the whole week (L).
struct AgendaWidget: View {
    let accent: Color
    @ObservedObject private var calendar = CalendarMonitor.shared
    @Environment(\.notchItemSize) private var size

    private struct Day: Identifiable {
        let id: Double
        let title: String
        let events: [CalendarMonitor.Event]
    }

    private var days: [Day] {
        let count = size == .small ? 1 : size == .medium ? 3 : 7
        let today = CalendarMonitor.dayStart(Date())
        var result: [Day] = []
        for event in calendar.upcoming {
            let day = CalendarMonitor.dayStart(event.start)
            // Events that started before today belong to today.
            let key = day < today ? today : day
            if let last = result.last, last.id == key {
                result[result.count - 1] = Day(id: key, title: last.title, events: last.events + [event])
            } else {
                guard result.count < count else { break }
                let date = Date(timeIntervalSinceReferenceDate: key)
                result.append(Day(id: key, title: CalendarMonitor.dayTitle(date), events: [event]))
            }
        }
        return result
    }

    var body: some View {
        if !calendar.authorized {
            Button("Connect calendar") { calendar.requestAccess() }
                .buttonStyle(.plain).foregroundColor(accent)
        } else {
            let list = days
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    if list.isEmpty {
                        Label("Nothing planned", systemImage: "calendar").foregroundColor(.white.opacity(0.6))
                    }
                    ForEach(list) { day in
                        Text(day.title.uppercased())
                            .font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.45))
                        ForEach(day.events) { event in row(event) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture { calendar.openCalendar() }
        }
    }

    private func row(_ event: CalendarMonitor.Event) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(verbatim: event.isAllDay ? "All day" : CalendarMonitor.clock(event.start))
                .foregroundColor(.white.opacity(0.6)).monospacedDigit()
                .frame(width: 44, alignment: .leading)
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color(.sRGB, red: event.red, green: event.green, blue: event.blue, opacity: 1))
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: event.title).foregroundColor(.white).lineLimit(1)
                if !event.location.isEmpty {
                    Text(verbatim: event.location).foregroundColor(.white.opacity(0.5)).lineLimit(1)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct WeatherWidget: View {
    @ObservedObject private var weather = WeatherMonitor.shared
    @Environment(\.notchItemSize) private var size

    var body: some View {
        if let w = weather.weather {
            HStack(spacing: 6) {
                Image(systemName: w.symbol).symbolRenderingMode(.multicolor)
                    .font(.system(size: 16))
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(w.temperature.safeInt)° · \(w.summary)").foregroundColor(.white).lineLimit(1)
                    if size != .small {
                        Text("\(w.place) · \(w.low.safeInt)° / \(w.high.safeInt)°")
                            .foregroundColor(.white.opacity(0.6)).lineLimit(1)
                    }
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
    @Environment(\.notchItemSize) private var size

    private var ringSide: CGFloat { 66 }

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
                        .font(.system(size: ringSide * 0.23, weight: .semibold).monospacedDigit())
                        .foregroundColor(.white)
                }
                .frame(width: ringSide, height: ringSide)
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
    @Environment(\.notchItemSize) private var size

    var body: some View {
        let from = Date().addingTimeInterval(-3600)
        let cpu = stats.series({ $0.cpu }, last: 3600, limit: 120).map { LineChart.Point(date: $0.0, value: $0.1) }
        let temp = stats.series({ $0.cpuTemp }, last: 3600, limit: 120).map { LineChart.Point(date: $0.0, value: $0.1) }
        VStack(alignment: .leading, spacing: 4) {
            sectionTitle("LAST HOUR")
            if cpu.count < 2 {
                Text("Collecting data…").foregroundColor(.white.opacity(0.5))
            } else {
                Sparkline(points: cpu, color: .blue, start: from, end: Date()).frame(height: chartHeight)
                Sparkline(points: temp, color: .orange, start: from, end: Date()).frame(height: chartHeight)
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

extension ActivityChartWidget {
    fileprivate var chartHeight: CGFloat { size == .large ? 40 : 30 }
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
    @State private var dragStartWidths: [Double]?
    @AppStorage(Keys.expandedHeight) private var expandedHeight = 196.0
    @AppStorage(Keys.expandedWidth) private var expandedWidth = 560.0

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

                    Hint("Drag items into a column of the notch, or onto another item to put it before it. Drag an item back to \"Available\" (or click ✕) to remove it from this tab. Click S / M / L on an item to change its size, and drag the bars between columns to change their width.")

                    columnsEditor(page)

                    HStack(spacing: 12) {
                        Text("Notch height")
                        Slider(value: $expandedHeight, in: 150...360, step: 10).frame(maxWidth: 260)
                        Text("\(expandedHeight.safeInt) px").monospacedDigit().frame(width: 56, alignment: .leading)
                        Spacer()
                        Button("Reset widths and sizes") {
                            store.config.update(page.id) { $0.widths = nil; $0.sizes = nil }
                        }
                        .disabled(page.widths == nil && page.sizes == nil)
                    }

                    available(page)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Preview").font(.headline)
                        NotchPageView(pageID: page.id, accent: accent)
                            .frame(width: max(expandedWidth, 480) - 44,
                                   height: max(expandedHeight, 150) - 26, alignment: .topLeading)
                            .padding(.horizontal, 22).padding(.vertical, 13)
                            .background(RoundedRectangle(cornerRadius: 24).fill(Color.black))
                            .environment(\.colorScheme, .dark)
                            .allowsHitTesting(false)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                HStack {
                    Hint("Each column has room for about two or three items. Items turned off in their own settings (AI, notifications, calendar, weather, statistics) stay hidden.")
                    Spacer()
                    Button("Reset all tabs") {
                        store.reset()
                        pageID = (store.config.pages.first?.id ?? "home")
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
                        pageID = (store.config.pages.first?.id ?? "home")
                    }
                }
        }
    }

    // MARK: Columns

    private func columnsEditor(_ page: NotchPageConfig) -> some View {
        GeometryReader { geo in
            let handle: CGFloat = 12
            let free = max(geo.size.width - 2 * handle, 120)
            let total = NotchColumn.allCases.reduce(0) { $0 + page.width($1) }
            HStack(alignment: .top, spacing: 0) {
                ForEach(NotchColumn.allCases) { column in
                    if column != .left {
                        widthHandle(page, left: column == .middle ? .left : .middle, right: column,
                                    pixelsPerUnit: free / CGFloat(max(total, 0.1)))
                            .frame(width: handle)
                    }
                    columnEditor(column, page: page)
                        .frame(width: max(free * CGFloat(page.width(column) / max(total, 0.1)), 60))
                }
            }
        }
        .frame(height: 220)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 22).fill(Color.black))
    }

    /// The bar between two columns: drag it to give one of them more room.
    private func widthHandle(_ page: NotchPageConfig, left: NotchColumn, right: NotchColumn,
                             pixelsPerUnit: CGFloat) -> some View {
        ZStack {
            Color.clear
            Capsule().fill(Color.white.opacity(dragStartWidths == nil ? 0.25 : 0.6)).frame(width: 4, height: 44)
        }
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { drag in
                    let start = dragStartWidths ?? NotchColumn.allCases.map { page.width($0) }
                    if dragStartWidths == nil { dragStartWidths = start }
                    let amount = Double(drag.translation.width / max(pixelsPerUnit, 1))
                    // Dragging right gives the left column more room.
                    store.config.update(page.id) { $0.shiftWidth(from: right, to: left, amount: amount, start: start) }
                }
                .onEnded { _ in dragStartWidths = nil }
        )
        .help("Drag to change the width of the columns")
    }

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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                let size = page.size(of: widget)
                Button {
                    store.config.update(page.id) { $0.setSize(size.next, for: widget) }
                } label: {
                    Text(size.letter).font(.system(size: 9, weight: .heavy))
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(Color.white.opacity(size == .medium ? 0.2 : 0.4)))
                }
                .buttonStyle(.plain)
                .help("Size: \(size.title). Click for \(size.next.title.lowercased()).")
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
