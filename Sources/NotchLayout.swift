import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
// Customizable notch pages.
//
// The open notch has two pages (Home and Tools). Each page has three columns:
// left (wide), middle and right. Each column holds a list of widgets, in order.
// The layout is edited by drag and drop in Settings → Layout and saved in the
// app's settings as JSON.
// ─────────────────────────────────────────────────────────────────────────────

/// Everything that can be placed in the notch.
enum NotchWidget: String, Codable, CaseIterable, Identifiable {
    case nowPlaying, volume, ai, notifications, clock, calendar, weather, timer, system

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
        }
    }
}

enum NotchPage: String, Codable, CaseIterable, Identifiable {
    case home, tools
    var id: String { rawValue }
    var title: String { self == .home ? "Home" : "Tools" }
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

/// Where every widget goes. Each widget appears at most once.
struct NotchLayoutConfig: Codable, Equatable {
    /// [page: [column: widgets]] stored with string keys for JSON.
    var pages: [String: [[NotchWidget]]]

    static let standard = NotchLayoutConfig(pages: [
        NotchPage.home.rawValue: [[.nowPlaying], [], [.volume, .ai, .notifications]],
        NotchPage.tools.rawValue: [[.clock, .calendar, .weather], [.timer], [.system]],
    ])

    func widgets(_ page: NotchPage, _ column: NotchColumn) -> [NotchWidget] {
        let columns = pages[page.rawValue] ?? []
        return columns.indices.contains(column.rawValue) ? columns[column.rawValue] : []
    }

    var placed: Set<NotchWidget> {
        Set(pages.values.flatMap { $0.flatMap { $0 } })
    }

    /// Removes a widget from wherever it is.
    mutating func remove(_ widget: NotchWidget) {
        for (key, columns) in pages {
            pages[key] = columns.map { $0.filter { $0 != widget } }
        }
    }

    /// Moves (or adds) a widget to a column, before `before` if given, else at the end.
    mutating func place(_ widget: NotchWidget, page: NotchPage, column: NotchColumn, before: NotchWidget? = nil) {
        if widget == before { return }
        remove(widget)
        var columns = pages[page.rawValue] ?? [[], [], []]
        while columns.count < NotchColumn.allCases.count { columns.append([]) }
        var list = columns[column.rawValue]
        if let before, let index = list.firstIndex(of: before) {
            list.insert(widget, at: index)
        } else {
            list.append(widget)
        }
        columns[column.rawValue] = list
        pages[page.rawValue] = columns
    }
}

/// Loads and saves the layout. Shared by the notch and the editor.
final class NotchLayoutStore: ObservableObject {
    static let shared = NotchLayoutStore()
    private let key = "notchLayout"

    @Published var config: NotchLayoutConfig {
        didSet { save() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode(NotchLayoutConfig.self, from: data) {
            config = saved
        } else {
            config = .standard
        }
    }

    func reset() { config = .standard }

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

    let page: NotchPage
    let accent: Color
    @ObservedObject private var store = NotchLayoutStore.shared

    var body: some View {
        let columns = NotchColumn.allCases.map { Entry(column: $0, widgets: store.config.widgets(page, $0)) }
            .filter { !$0.widgets.isEmpty }
        // The first column is wide; if it is empty, the last one takes the free space.
        let wide = columns.contains(where: { $0.column == .left }) ? NotchColumn.left : columns.last?.column

        if columns.isEmpty {
            Text("This page is empty. Add items in Settings → Layout.")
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

    var body: some View {
        VStack(spacing: 6) {
            Text(timer.phase.rawValue.uppercased())
                .font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.45))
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
        .frame(maxWidth: .infinity)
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

// MARK: - Settings → Layout (drag and drop editor)

struct LayoutPane: View {
    @ObservedObject private var store = NotchLayoutStore.shared
    @AppStorage(Keys.accent) private var accentRaw = AccentChoice.white.rawValue
    @State private var page: NotchPage = .home

    var body: some View {
        let accent = AccentChoice.from(accentRaw).color
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Picker("Page", selection: $page) {
                        ForEach(NotchPage.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                    Spacer()
                    Button("Reset to default") { store.reset() }
                }

                Hint("Drag items into a column of the notch, or onto another item to put it before it. Drag an item back to \"Available\" (or click ✕) to remove it.")

                // Editable map of the page
                HStack(alignment: .top, spacing: 10) {
                    ForEach(NotchColumn.allCases) { column in
                        columnEditor(column)
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 22).fill(Color.black))

                // Items not placed anywhere yet
                VStack(alignment: .leading, spacing: 8) {
                    Text("Available").font(.headline)
                    let unused = NotchWidget.allCases.filter { !store.config.placed.contains($0) }
                    FlowRow(items: unused) { widget in chip(widget, removable: false) }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.3),
                                                                                    style: StrokeStyle(lineWidth: 1, dash: [4])))
                        .dropDestination(for: String.self) { items, _ in
                            for raw in items { if let w = NotchWidget(rawValue: raw) { store.config.remove(w) } }
                            return true
                        }
                    if unused.isEmpty {
                        Text("Everything is placed.").font(.caption).foregroundColor(.secondary)
                    }
                }

                // Live preview with real data
                VStack(alignment: .leading, spacing: 8) {
                    Text("Preview").font(.headline)
                    NotchPageView(page: page, accent: accent)
                        .padding(.horizontal, 22).padding(.vertical, 14)
                        .frame(width: 560, height: 170, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: 24).fill(Color.black))
                        .environment(\.colorScheme, .dark)
                        .allowsHitTesting(false)
                }

                Hint("Each column has room for about two or three items. Items turned off in their own settings (AI, notifications, calendar, weather, statistics) stay hidden.")
            }
            .padding(20)
        }
    }

    private func columnEditor(_ column: NotchColumn) -> some View {
        let widgets = store.config.widgets(page, column)
        return VStack(alignment: .leading, spacing: 6) {
            Text(column.title.uppercased())
                .font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.5))
            ForEach(widgets) { widget in
                chip(widget, removable: true)
                    .dropDestination(for: String.self) { items, _ in
                        for raw in items {
                            if let w = NotchWidget(rawValue: raw) {
                                store.config.place(w, page: page, column: column, before: widget)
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
                if let w = NotchWidget(rawValue: raw) { store.config.place(w, page: page, column: column) }
            }
            return true
        }
    }

    private func chip(_ widget: NotchWidget, removable: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: widget.symbol).frame(width: 16)
            Text(widget.title).lineLimit(1)
            if removable {
                Spacer(minLength: 0)
                Button { store.config.remove(widget) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(.plain)
                .help("Remove")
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
