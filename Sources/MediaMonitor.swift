import Cocoa

// ─────────────────────────────────────────────────────────────────────────────
// "Now playing": music, podcasts, videos (YouTube, Netflix…).
//
// Since macOS 15.4, Apple only lets its own apps read this information.
// Two sources are used:
//   1. media-control (free, open source: `brew install media-control`):
//      sees EVERYTHING that plays (Spotify, Music, Safari, Chrome, VLC…);
//   2. otherwise AppleScript: Spotify and Music only (no videos).
// ─────────────────────────────────────────────────────────────────────────────

struct NowPlaying: Equatable {
    var title: String
    var artist: String
    var album: String
    var playing: Bool
    var duration: Double?
    var elapsed: Double?
    var elapsedAt: Date
    var bundleID: String?
    var artwork: NSImage?

    /// Current position in the track, in seconds.
    func currentElapsed(at date: Date) -> Double? {
        guard let elapsed else { return nil }
        let value = playing ? elapsed + date.timeIntervalSince(elapsedAt) : elapsed
        if let duration, duration > 0 { return min(max(value, 0), duration) }
        return max(value, 0)
    }

    /// Icon of the app that is playing (Spotify, Safari…).
    var appIcon: NSImage? {
        guard let bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

final class MediaMonitor: ObservableObject {
    static let shared = MediaMonitor()

    enum Source { case none, mediaControl, appleScript }

    @Published private(set) var nowPlaying: NowPlaying?
    @Published private(set) var source: Source = .none

    static let mediaControlPaths = ["/opt/homebrew/bin/media-control", "/usr/local/bin/media-control"]
    var mediaControlPath: String? {
        Self.mediaControlPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private var process: Process?
    private var buffer = Data()
    private var state: [String: Any] = [:]
    private var lastArtworkData: String?
    private var lastElapsedRaw: Double?
    private var lastPlaying = false
    private var pollTimer: Timer?
    private let scriptQueue = DispatchQueue(label: "notchformac.applescript", qos: .utility)
    private var appleScriptBusy = false
    private var appleScriptApp: String?
    private var artworkURL: String?
    /// Bumped on every (re)start so callbacks from an old process are ignored.
    private var generation = 0

    // MARK: - Start / stop

    func start() {
        stop()
        if let path = mediaControlPath {
            startStream(path: path)
        } else {
            startAppleScriptPolling()
        }
    }

    func stop() {
        generation += 1
        pollTimer?.invalidate()
        pollTimer = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        buffer = Data()
        state = [:]
        source = .none
    }

    // MARK: - Source 1: media-control

    private func startStream(path: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = ["stream"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        let myGeneration = generation

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async {
                guard let self, self.generation == myGeneration else { return }
                self.consume(data)
            }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                guard let self, self.generation == myGeneration else { return }
                self.start() // the tool stopped on its own: restart it
            }
        }

        do {
            try p.run()
            process = p
            source = .mediaControl
        } catch {
            startAppleScriptPolling()
        }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            handleLine(line)
        }
    }

    private func handleLine(_ line: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        let payload = object["payload"] as? [String: Any] ?? [:]
        let isDiff = object["diff"] as? Bool ?? false

        if isDiff {
            for (key, value) in payload {
                if value is NSNull { state.removeValue(forKey: key) } else { state[key] = value }
            }
        } else {
            state = payload
        }
        publishFromState()
    }

    private func publishFromState() {
        guard let title = state["title"] as? String, !title.isEmpty else {
            nowPlaying = nil
            return
        }
        let playing = (state["playing"] as? Bool) ?? false
        let elapsedRaw = (state["elapsedTime"] as? NSNumber)?.doubleValue
        var elapsedAt = nowPlaying?.elapsedAt ?? Date()
        if elapsedRaw != lastElapsedRaw || playing != lastPlaying {
            elapsedAt = Date()
        }
        lastElapsedRaw = elapsedRaw
        lastPlaying = playing

        var artwork = nowPlaying?.artwork
        let artworkData = state["artworkData"] as? String
        if artworkData != lastArtworkData {
            lastArtworkData = artworkData
            artwork = artworkData
                .flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
                .flatMap { NSImage(data: $0) }
        }

        nowPlaying = NowPlaying(
            title: title,
            artist: state["artist"] as? String ?? "",
            album: state["album"] as? String ?? "",
            playing: playing,
            duration: (state["duration"] as? NSNumber)?.doubleValue,
            elapsed: elapsedRaw,
            elapsedAt: elapsedAt,
            bundleID: state["bundleIdentifier"] as? String,
            artwork: artwork
        )
    }

    // MARK: - Source 2: AppleScript (Spotify and Music only)

    private func startAppleScriptPolling() {
        source = .appleScript
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.pollAppleScript()
        }
        pollAppleScript()
    }

    /// Asks Spotify / Music what is playing. The AppleScript runs on a background queue
    /// with a time limit, so a frozen player can never freeze the notch.
    private func pollAppleScript() {
        guard !appleScriptBusy else { return }
        appleScriptBusy = true
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        scriptQueue.async { [weak self] in
            let result = Self.readPlayers(running: running)
            DispatchQueue.main.async {
                guard let self else { return }
                self.appleScriptBusy = false
                guard self.source == .appleScript else { return }
                self.apply(result)
            }
        }
    }

    private struct PlayerReading {
        let app: String
        let bundleID: String
        let parts: [String]
    }

    /// Background queue only.
    private static func readPlayers(running: Set<String>) -> PlayerReading? {
        let players = [("com.spotify.client", "Spotify"), ("com.apple.Music", "Music")]
        // Only ask apps that are already open (otherwise AppleScript would launch them).
        for (bundleID, name) in players where running.contains(bundleID) {
            let extra = name == "Spotify" ? " & linefeed & (artwork url of t)" : ""
            let script = """
            tell application "\(name)"
                if player state is stopped then return ""
                set t to current track
                return (name of t) & linefeed & (artist of t) & linefeed & (album of t) & linefeed & ((player state is playing) as string) & linefeed & ((duration of t) as string) & linefeed & ((player position) as string)\(extra)
            end tell
            """
            guard let output = runAppleScript(script), !output.isEmpty else { continue }
            let parts = output.components(separatedBy: "\n")
            guard parts.count >= 6 else { continue }
            return PlayerReading(app: name, bundleID: bundleID, parts: parts)
        }
        return nil
    }

    private func apply(_ reading: PlayerReading?) {
        guard let reading else {
            appleScriptApp = nil
            if nowPlaying != nil { nowPlaying = nil }
            return
        }
        let parts = reading.parts
        let isSpotify = reading.app == "Spotify"
        // Some locales write decimals with a comma.
        func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }
        var duration = number(parts[4])
        if isSpotify, let d = duration { duration = d / 1000 } // Spotify reports milliseconds
        let playing = parts[3] == "true"

        var artwork = nowPlaying?.bundleID == reading.bundleID ? nowPlaying?.artwork : nil
        if isSpotify, parts.count >= 7, parts[6] != artworkURL {
            artworkURL = parts[6]
            artwork = nil
            loadArtwork(from: parts[6])
        }

        appleScriptApp = reading.app
        nowPlaying = NowPlaying(
            title: parts[0], artist: parts[1], album: parts[2],
            playing: playing, duration: duration, elapsed: number(parts[5]),
            elapsedAt: Date(), bundleID: reading.bundleID, artwork: artwork
        )
    }

    private func loadArtwork(from string: String) {
        guard let url = URL(string: string) else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self, self.artworkURL == string else { return }
                self.nowPlaying?.artwork = image
            }
        }.resume()
    }

    /// Runs AppleScript through osascript with a 3-second limit (background queue only).
    @discardableResult
    private static func runAppleScript(_ code: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", code]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }

        if done.wait(timeout: .now() + 3) == .timedOut {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines)
    }

    // MARK: - Commands

    func togglePlayPause() { send("toggle-play-pause", appleScript: "playpause") }
    func nextTrack() { send("next-track", appleScript: "next track") }
    func previousTrack() { send("previous-track", appleScript: "previous track") }

    private func send(_ command: String, appleScript: String) {
        if source == .mediaControl, let path = mediaControlPath {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = [command]
            try? p.run()
        } else if let app = appleScriptApp {
            scriptQueue.async { Self.runAppleScript("tell application \"\(app)\" to \(appleScript)") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.pollAppleScript() }
        }
    }

    /// Brings the app that is playing to the front.
    func openPlayer() {
        guard let id = nowPlaying?.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
