import Cocoa

// ─────────────────────────────────────────────────────────────────────────────
// AI tracking.
//
//   • Claude Code: reads the local session logs Claude Code writes in
//     ~/.claude/projects (or ~/.config/claude/projects) to count today's
//     tokens and to know how long the current session has been running.
//   • Other AI tools: shows how long they have been open, for desktop apps
//     (Claude, ChatGPT, Cursor…) and command line tools (claude, codex,
//     gemini, aider, ollama).
//
// Everything is read locally; nothing is sent anywhere. AI used in a web
// browser (claude.ai, chatgpt.com…) cannot be seen this way.
// ─────────────────────────────────────────────────────────────────────────────

struct RunningAI: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let since: Date
    let icon: NSImage?
}

struct TokenUsage: Equatable {
    var input = 0
    var output = 0
    var cacheWrite = 0
    var cacheRead = 0
    var total: Int { input + output + cacheWrite + cacheRead }
}

final class AIMonitor: ObservableObject {
    static let shared = AIMonitor()

    /// Claude Code tokens used today.
    @Published private(set) var today = TokenUsage()
    /// Start of the Claude Code session in use (last write less than 2 minutes ago).
    @Published private(set) var sessionStart: Date?
    /// Claude Code wrote to its log in the last few seconds: it is working.
    @Published private(set) var claudeCodeWorking = false
    /// AI apps and tools currently running.
    @Published private(set) var running: [RunningAI] = []

    private let queue = DispatchQueue(label: "notchformac.ai-monitor", qos: .utility)
    private var timer: Timer?

    // Only touched on `queue`.
    private var offsets: [String: UInt64] = [:]
    private var seenMessages = Set<String>()
    private var usage = TokenUsage()
    private var day = ""
    private var sessionStarts: [String: Date] = [:]

    private static let desktopApps: [(bundleID: String, name: String)] = [
        ("com.anthropic.claudefordesktop", "Claude"),
        ("com.openai.chat", "ChatGPT"),
        ("com.todesktop.230313mzl4w4u92", "Cursor"),
        ("com.exafunction.windsurf", "Windsurf"),
        ("ai.perplexity.mac", "Perplexity"),
    ]
    private static let commandLineTools: [String: String] = [
        "claude": "Claude Code", "codex": "Codex", "gemini": "Gemini CLI",
        "aider": "Aider", "ollama": "Ollama",
    ]

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.poll() }
        poll()
    }

    private func poll() {
        guard Prefs.aiEnabled else {
            if claudeCodeWorking { claudeCodeWorking = false }
            return
        }
        let apps = NSWorkspace.shared.runningApplications
        queue.async { [weak self] in
            guard let self else { return }
            let scan = self.scanClaudeCode()
            let ais = self.findRunningAIs(apps: apps)
            DispatchQueue.main.async {
                if self.today != scan.usage { self.today = scan.usage }
                if self.sessionStart != scan.sessionStart { self.sessionStart = scan.sessionStart }
                if self.claudeCodeWorking != scan.working { self.claudeCodeWorking = scan.working }
                if self.running != ais { self.running = ais }
            }
        }
    }

    // MARK: - Claude Code logs

    private var logRoots: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [home.appendingPathComponent(".claude/projects"),
                home.appendingPathComponent(".config/claude/projects")]
    }

    private func scanClaudeCode() -> (usage: TokenUsage, sessionStart: Date?, working: Bool) {
        let todayString = Self.dayString(Date())
        if todayString != day { // new day: start counting from zero again
            day = todayString
            offsets = [:]
            seenMessages = []
            usage = TokenUsage()
        }

        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        var newest: (url: URL, date: Date)?

        for root in logRoots {
            guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: keys) else { continue }
            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      let modified = values.contentModificationDate,
                      Calendar.current.isDateInToday(modified) else { continue }
                if newest == nil || modified > newest!.date { newest = (url, modified) }
                readNewLines(of: url, size: UInt64(values.fileSize ?? 0))
            }
        }

        var start: Date?
        var working = false
        if let newest {
            let age = Date().timeIntervalSince(newest.date)
            working = age < 12
            if age < 120 { start = sessionStart(of: newest.url) }
        }
        return (usage, start, working)
    }

    /// Reads only what was appended to the file since the last pass.
    private func readNewLines(of url: URL, size: UInt64) {
        let offset = offsets[url.path] ?? 0
        guard size > offset, let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd(), let lastNewline = data.lastIndex(of: 0x0A) else { return }

        let complete = data[data.startIndex...lastNewline]
        offsets[url.path] = offset + UInt64(complete.count)
        let usageMarker = Data("\"usage\"".utf8)
        for line in complete.split(separator: 0x0A) where line.range(of: usageMarker) != nil {
            countUsage(in: Data(line))
        }
    }

    private func countUsage(in line: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "assistant",
              let message = object["message"] as? [String: Any],
              let tokens = message["usage"] as? [String: Any] else { return }

        if let stamp = object["timestamp"] as? String, let date = Self.parseDate(stamp),
           !Calendar.current.isDateInToday(date) { return }

        // The same answer can be logged several times while it streams: count it once.
        let key = "\(message["id"] as? String ?? UUID().uuidString)|\(object["requestId"] as? String ?? "")"
        guard seenMessages.insert(key).inserted else { return }

        usage.input += tokens["input_tokens"] as? Int ?? 0
        usage.output += tokens["output_tokens"] as? Int ?? 0
        usage.cacheWrite += tokens["cache_creation_input_tokens"] as? Int ?? 0
        usage.cacheRead += tokens["cache_read_input_tokens"] as? Int ?? 0
    }

    /// Time of the first entry of a session file.
    private func sessionStart(of url: URL) -> Date? {
        if let cached = sessionStarts[url.path] { return cached }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 256 * 1024) else { return nil }
        for line in head.split(separator: 0x0A) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let stamp = object["timestamp"] as? String,
                  let date = Self.parseDate(stamp) else { continue }
            sessionStarts[url.path] = date
            return date
        }
        return nil
    }

    private static func dayString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain = ISO8601DateFormatter()

    private static func parseDate(_ string: String) -> Date? {
        isoFractional.date(from: string) ?? isoPlain.date(from: string)
    }

    // MARK: - Running AI apps and tools

    private func findRunningAIs(apps: [NSRunningApplication]) -> [RunningAI] {
        var result: [RunningAI] = []
        for (bundleID, name) in Self.desktopApps {
            if let app = apps.first(where: { $0.bundleIdentifier == bundleID }), let launched = app.launchDate {
                result.append(RunningAI(name: name, since: launched, icon: app.icon))
            }
        }
        for (name, since) in commandLineAIs() {
            result.append(RunningAI(name: name, since: since, icon: nil))
        }
        return result.sorted { $0.since < $1.since }
    }

    /// Uses `ps` to find AI command line tools and how long they have been running.
    private func commandLineAIs() -> [(String, Date)] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "etime=,comm="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return [] }

        var longest: [String: Double] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
            guard parts.count == 2,
                  let name = Self.commandLineTools[(String(parts[1]) as NSString).lastPathComponent],
                  let seconds = Self.parseElapsed(String(parts[0])) else { continue }
            longest[name] = max(longest[name] ?? 0, seconds)
        }
        return longest.map { ($0.key, Date().addingTimeInterval(-$0.value)) }
    }

    /// `ps` elapsed time: [[dd-]hh:]mm:ss
    private static func parseElapsed(_ string: String) -> Double? {
        var days = 0.0
        var rest = Substring(string)
        if let dash = rest.firstIndex(of: "-") {
            days = Double(rest[..<dash]) ?? 0
            rest = rest[rest.index(after: dash)...]
        }
        let numbers = rest.split(separator: ":").compactMap { Double($0) }
        guard !numbers.isEmpty else { return nil }
        let seconds = numbers.reduce(0) { $0 * 60 + $1 }
        return days * 86_400 + seconds
    }
}
