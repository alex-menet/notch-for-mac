import SwiftUI
import UniformTypeIdentifiers

// ─────────────────────────────────────────────────────────────────────────────
// Drawing the notch: a black shape that grows depending on what is going on.
// ─────────────────────────────────────────────────────────────────────────────

/// Notch shape: flush with the top, rounded bottom corners, small "ears" at the top.
struct NotchShape: Shape {
    var bottomRadius: CGFloat
    var ear: CGFloat = NotchModel.ear

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let t = ear
        let b = min(bottomRadius, rect.height / 2, (rect.width - 2 * t) / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t, y: rect.minY + t),
                       control: CGPoint(x: rect.minX + t, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY - b))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t + b, y: rect.maxY),
                       control: CGPoint(x: rect.minX + t, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - t, y: rect.maxY - b),
                       control: CGPoint(x: rect.maxX - t, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                       control: CGPoint(x: rect.maxX - t, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

struct NotchRootView: View {
    @ObservedObject private var model = NotchModel.shared
    @ObservedObject private var media = MediaMonitor.shared
    @ObservedObject private var ai = AIMonitor.shared
    @ObservedObject private var focusTimer = FocusTimer.shared
    @AppStorage(Keys.accent) private var accentRaw = AccentChoice.white.rawValue
    // Read so the view redraws as soon as these settings change.
    @AppStorage(Keys.showMusicActivity) private var showMusic = true
    @AppStorage(Keys.aiWings) private var aiWings = true
    @AppStorage(Keys.timerWings) private var timerWings = true
    @AppStorage(Keys.expandedWidth) private var expandedWidth = 560.0

    var body: some View {
        let layout = model.layout
        let size = model.size(for: layout)
        let accent = AccentChoice.from(accentRaw).color
        let big = layout == .expanded || layout == .toast

        ZStack(alignment: .top) {
            NotchShape(bottomRadius: big ? 24 : 12)
                .fill(Color.black)

            Group {
                switch layout {
                case .collapsed: Color.clear
                case .wings: WingsView(accent: accent)
                case .toast: ToastView()
                case .expanded: ExpandedView(accent: accent)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipped()
            .transition(.opacity)
        }
        .frame(width: size.width + 2 * NotchModel.ear, height: size.height)
        .shadow(color: .black.opacity(big ? 0.45 : 0), radius: 12, y: 4)
        .contentShape(Rectangle())
        // Simultaneous, so it never steals clicks from the buttons inside the panel.
        .simultaneousGesture(TapGesture().onEnded { if layout != .expanded { model.expanded = true } })
        .contextMenu {
            Button("Settings…") { AppDelegate.shared?.openSettings() }
            Button("Quit Notch for Mac") { NSApp.terminate(nil) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: layout)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: size)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Wings (volume, charging, music, AI)

struct WingsView: View {
    let accent: Color
    @ObservedObject private var model = NotchModel.shared
    @ObservedObject private var media = MediaMonitor.shared
    @ObservedObject private var ai = AIMonitor.shared

    var body: some View {
        HStack(spacing: 0) {
            left.frame(width: model.wingWidth, height: model.notchSize.height)
            Spacer().frame(width: model.notchSize.width)
            right.frame(width: model.wingWidth, height: model.notchSize.height)
        }
    }

    @ViewBuilder private var left: some View {
        switch model.wings {
        case .volume(_, let muted)?:
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
        case .battery?:
            Image(systemName: "bolt.fill").font(.system(size: 13, weight: .semibold)).foregroundColor(.green)
        case .music?:
            if let art = media.nowPlaying?.artwork ?? media.nowPlaying?.appIcon {
                Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 5))
            } else {
                Image(systemName: "music.note").foregroundColor(.white)
            }
        case .timer?:
            Image(systemName: "timer").font(.system(size: 13, weight: .semibold)).foregroundColor(accent)
        case .ai?:
            Image(systemName: "sparkles").font(.system(size: 13, weight: .semibold)).foregroundColor(accent)
                .symbolEffect(.pulse)
        case nil:
            Color.clear
        }
    }

    @ViewBuilder private var right: some View {
        switch model.wings {
        case .volume(let level, let muted)?:
            LevelBar(value: muted ? 0 : Double(level), color: accent).frame(width: 36, height: 5)
        case .battery(let percent)?:
            Text("\(percent)%").font(.system(size: 11, weight: .semibold)).foregroundColor(.green).fixedSize()
        case .music?:
            Equalizer(color: accent, active: media.nowPlaying?.playing == true)
        case .timer?:
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(Format.clock(FocusTimer.shared.remaining(at: context.date)))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(.white).fixedSize()
            }
        case .ai?:
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(Format.clock(context.date.timeIntervalSince(ai.sessionStart ?? context.date)))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(.white).fixedSize()
            }
        case nil:
            Color.clear
        }
    }
}

/// Small level bar (volume, progress).
struct LevelBar: View {
    var value: Double
    var color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.2))
                Capsule().fill(color).frame(width: geo.size.width * CGFloat(min(max(value, 0), 1)))
            }
        }
    }
}

/// Animated equalizer bars while something plays.
struct Equalizer: View {
    var color: Color
    var active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let phase = t * (2.6 + Double(i) * 0.9) + Double(i) * 1.3
                    let height = active ? 4 + 10 * abs(sin(phase)) : 3
                    Capsule().fill(color).frame(width: 3, height: CGFloat(height))
                }
            }
            .frame(height: 16)
        }
    }
}

// MARK: - Alert banner

struct ToastView: View {
    @ObservedObject private var model = NotchModel.shared

    var body: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: model.notchSize.height)
            if case .toast(let toast)? = model.hud {
                HStack(spacing: 12) {
                    if let icon = toast.icon {
                        Image(nsImage: icon).resizable().frame(width: 38, height: 38)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(toast.title).font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                            .lineLimit(1)
                        Text(toast.body).font(.system(size: 12)).foregroundColor(.white.opacity(0.75))
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 22)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    if let action = toast.action {
                        action()
                    } else if let url = toast.appURL {
                        NSWorkspace.shared.openApplication(at: url, configuration: .init())
                    }
                    model.dismissHUD()
                }
            }
        }
    }
}

// MARK: - Big panel (on hover)

struct ExpandedView: View {
    let accent: Color
    @ObservedObject private var model = NotchModel.shared
    @ObservedObject private var battery = BatteryMonitor.shared
    @ObservedObject private var shelf = FileShelf.shared
    @AppStorage(Keys.shelfEnabled) private var shelfEnabled = true
    @State private var dropTargeted = false

    private var tabs: [PanelTab] { shelfEnabled ? PanelTab.allCases : [.home, .tools] }

    var body: some View {
        VStack(spacing: 0) {
            // The strip next to the camera stays empty: macOS does not reliably deliver
            // clicks there. The page buttons and status sit just below it.
            Color.clear.frame(height: model.notchSize.height)

            HStack(spacing: 4) {
                ForEach(tabs, id: \.self) { tab in
                    Button { model.tab = tab } label: {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(model.tab == tab ? .black : .white.opacity(0.75))
                            .frame(width: 30, height: 22)
                            .background(Capsule().fill(model.tab == tab ? accent : Color.white.opacity(0.08)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(tab.rawValue.capitalized)
                }
                Spacer()
                if let percent = battery.percent {
                    HStack(spacing: 4) {
                        Image(systemName: battery.charging ? "battery.100.bolt" : batterySymbol(percent))
                        Text("\(percent)%")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(percent <= 20 && !battery.charging ? .red : .white.opacity(0.8))
                }
                Button {
                    model.expanded = false
                    AppDelegate.shared?.openSettings()
                } label: {
                    Image(systemName: "gearshape.fill").foregroundColor(.white.opacity(0.8))
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Settings")
                .padding(.leading, 6)
            }
            .padding(.horizontal, 22)
            .padding(.top, 4)
            .frame(height: 28)

            Group {
                switch model.tab {
                case .home:
                    HStack(alignment: .top, spacing: 16) {
                        NowPlayingCard(accent: accent).frame(maxWidth: .infinity, alignment: .leading)
                        Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1)
                        SidePanel(accent: accent).frame(width: 200)
                    }
                case .tools:
                    ToolsPage(accent: accent)
                case .shelf:
                    ShelfPage(accent: accent, targeted: dropTargeted)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 14)
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard shelfEnabled else { return false }
            model.tab = .shelf
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { FileShelf.shared.add([url]) }
                }
            }
            return true
        }
        .onChange(of: dropTargeted) { _, targeted in
            if targeted && shelfEnabled { model.tab = .shelf }
        }
    }

    private func batterySymbol(_ percent: Int) -> String {
        switch percent {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}

// MARK: - Tools page: date, calendar, weather, timer, CPU / memory / temperature

struct ToolsPage: View {
    let accent: Color
    @ObservedObject private var calendar = CalendarMonitor.shared
    @ObservedObject private var weather = WeatherMonitor.shared
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var stats = SystemStats.shared
    @AppStorage(Keys.calendarEnabled) private var calendarEnabled = true
    @AppStorage(Keys.weatherEnabled) private var weatherEnabled = true
    @AppStorage(Keys.statsEnabled) private var statsEnabled = true

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            // Day, next event and weather
            VStack(alignment: .leading, spacing: 8) {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                            .font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                        Text(context.date.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 11)).foregroundColor(.white.opacity(0.6))
                    }
                }
                if calendarEnabled { calendarBlock }
                if weatherEnabled { weatherBlock }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            divider
            timerBlock.frame(width: 130)

            if statsEnabled {
                divider
                statsBlock.frame(width: 130)
            }
        }
        .font(.system(size: 11))
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1)
    }

    @ViewBuilder private var calendarBlock: some View {
        if let event = calendar.next {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: event.color ?? .systemBlue)).frame(width: 3, height: 26)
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

    @ViewBuilder private var weatherBlock: some View {
        if let w = weather.weather {
            HStack(spacing: 6) {
                Image(systemName: w.symbol).symbolRenderingMode(.multicolor).font(.system(size: 16))
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(Int(w.temperature.rounded()))° · \(w.summary)").foregroundColor(.white).lineLimit(1)
                    Text("\(w.place) · \(Int(w.low.rounded()))° / \(Int(w.high.rounded()))°")
                        .foregroundColor(.white.opacity(0.6)).lineLimit(1)
                }
            }
        } else if let problem = weather.problem {
            Text(problem).foregroundColor(.white.opacity(0.5)).lineLimit(2)
        }
    }

    private var timerBlock: some View {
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
    }

    private var statsBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            gauge("CPU", value: stats.cpu, detail: "\((stats.cpu * 100).safeInt)%")
            gauge("Memory", value: stats.memoryTotal > 0 ? stats.memoryUsed / stats.memoryTotal : 0,
                  detail: String(format: "%.1f / %.0f GB", stats.memoryUsed / 1_073_741_824,
                                 stats.memoryTotal / 1_073_741_824))
            let state = ThermalState.label
            HStack(spacing: 5) {
                Image(systemName: "thermometer.medium").foregroundColor(state.hot ? .orange : .white.opacity(0.7))
                if let t = stats.temperature {
                    Text("CPU \(Int(t.rounded()))°C").foregroundColor(.white)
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
            LevelBar(value: value, color: value > 0.85 ? .orange : accent).frame(height: 4)
        }
    }

    private func smallButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Shelf page: files dropped on the notch

struct ShelfPage: View {
    let accent: Color
    let targeted: Bool
    @ObservedObject private var shelf = FileShelf.shared

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .foregroundColor(targeted ? accent : Color.white.opacity(0.2))

            if shelf.items.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 22))
                    Text("Drop files here to keep them at hand").font(.system(size: 11))
                }
                .foregroundColor(.white.opacity(0.55))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(shelf.items, id: \.self) { url in
                            ShelfItem(url: url)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                Button("Clear") { shelf.clear() }
                    .buttonStyle(.plain).font(.system(size: 10)).foregroundColor(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(8)
            }
        }
    }
}

struct ShelfItem: View {
    let url: URL
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 44, height: 44)
            Text(url.lastPathComponent).font(.system(size: 10)).foregroundColor(.white)
                .lineLimit(2).multilineTextAlignment(.center).frame(width: 74)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10).fill(hovering ? Color.white.opacity(0.12) : .clear))
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button { FileShelf.shared.remove(url) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
            }
        }
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .help("Drag it anywhere · double-click to open")
    }
}

struct NowPlayingCard: View {
    let accent: Color
    @ObservedObject private var media = MediaMonitor.shared

    var body: some View {
        if let np = media.nowPlaying {
            HStack(alignment: .center, spacing: 14) {
                Group {
                    if let art = np.artwork ?? np.appIcon {
                        Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            Color.white.opacity(0.1)
                            Image(systemName: "music.note").font(.title).foregroundColor(.white.opacity(0.6))
                        }
                    }
                }
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .onTapGesture { media.openPlayer() }

                VStack(alignment: .leading, spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(np.title).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                            .lineLimit(1)
                        Text(np.artist.isEmpty ? np.album : np.artist).font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.65)).lineLimit(1)
                    }
                    if let duration = np.duration, duration > 0 {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let elapsed = np.currentElapsed(at: context.date) ?? 0
                            HStack(spacing: 6) {
                                Text(Format.clock(elapsed))
                                LevelBar(value: elapsed / duration, color: accent).frame(height: 4)
                                Text(Format.clock(duration))
                            }
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundColor(.white.opacity(0.55))
                        }
                    }
                    HStack(spacing: 22) {
                        controlButton("backward.fill") { media.previousTrack() }
                        controlButton(np.playing ? "pause.fill" : "play.fill", size: 20) { media.togglePlayPause() }
                        controlButton("forward.fill") { media.nextTrack() }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Label("Nothing playing", systemImage: "music.note")
                    .font(.system(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.8))
                Text(media.source == .mediaControl
                     ? "Play some music or a video: it will show up here."
                     : "Spotify and Music are detected. For videos and other apps, install media-control (see Settings → Music).")
                    .font(.system(size: 11)).foregroundColor(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
    }

    private func controlButton(_ symbol: String, size: CGFloat = 15, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).foregroundColor(.white)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SidePanel: View {
    let accent: Color
    @ObservedObject private var volume = VolumeMonitor.shared
    @ObservedObject private var badges = BadgeMonitor.shared
    @ObservedObject private var ai = AIMonitor.shared
    @ObservedObject private var model = NotchModel.shared
    @AppStorage(Keys.aiEnabled) private var aiEnabled = true
    @AppStorage(Keys.notificationsEnabled) private var notificationsEnabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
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

            if aiEnabled { aiSection }
            if notificationsEnabled { notificationSection }
        }
    }

    @ViewBuilder private var aiSection: some View {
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
                ForEach(ai.running.filter { $0.name != "Claude Code" }.prefix(notificationsEnabled ? 1 : 2)) { tool in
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

    @ViewBuilder private var notificationSection: some View {
        sectionTitle("NOTIFICATIONS")
        if badges.badges.isEmpty && model.recentToasts.isEmpty {
            Text("No new notifications").font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
        } else {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(model.recentToasts.prefix(1)) { toast in
                    row(icon: toast.icon, title: toast.title, detail: toast.body, url: toast.appURL)
                }
                ForEach(badges.badges.prefix(model.recentToasts.isEmpty ? 2 : 1)) { badge in
                    row(icon: badge.icon, title: badge.name, detail: nil, url: badge.appURL, badge: badge.label)
                }
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.45))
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
