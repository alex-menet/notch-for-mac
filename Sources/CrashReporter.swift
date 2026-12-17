import Foundation

// ─────────────────────────────────────────────────────────────────────────────
// Local crash log, so a crash can be understood without digging in macOS logs.
//
//   • Everything the app prints to the console (including Swift's own
//     "Fatal error: …" message) goes to console.log. The previous run's file is
//     kept as console-previous.log.
//   • If the app crashes, a short report (what crashed, where, and which
//     settings page was open) is written to crash.log.
//
// Both stay in ~/Library/Application Support/Notch for Mac. Nothing is sent
// anywhere: Settings → General shows the report and lets you copy it.
// ─────────────────────────────────────────────────────────────────────────────

enum CrashReporter {
    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Notch for Mac", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static let crashURL = folder.appendingPathComponent("crash.log")
    static let consoleURL = folder.appendingPathComponent("console.log")
    static let previousConsoleURL = folder.appendingPathComponent("console-previous.log")

    /// What the user was doing (for example the settings page that was open).
    static var breadcrumb = "Starting"

    static func install() {
        let fm = FileManager.default
        // Keep the previous run's console output (it holds Swift's crash message).
        try? fm.removeItem(at: previousConsoleURL)
        if fm.fileExists(atPath: consoleURL.path) { try? fm.moveItem(at: consoleURL, to: previousConsoleURL) }
        freopen(consoleURL.path, "w", stderr)
        setvbuf(stderr, nil, _IONBF, 0)

        NSSetUncaughtExceptionHandler { exception in
            CrashReporter.write(kind: "Exception \(exception.name.rawValue): \(exception.reason ?? "")",
                                stack: exception.callStackSymbols)
        }
        for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE] {
            signal(sig) { number in
                CrashReporter.write(kind: "Signal \(number)", stack: Thread.callStackSymbols)
                signal(number, SIG_DFL)
                raise(number)
            }
        }
    }

    private static func write(kind: String, stack: [String]) {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let commit = (Bundle.main.infoDictionary?["NFMCommit"] as? String).map { String($0.prefix(7)) } ?? "?"
        var text = "Notch for Mac \(version) (\(commit)) crashed on \(Date())\n"
        text += "Doing: \(breadcrumb)\n\(kind)\n\n"
        text += stack.prefix(40).joined(separator: "\n")
        try? text.write(to: crashURL, atomically: false, encoding: .utf8)
    }

    /// The last crash report, with the end of that run's console output.
    static func pendingReport() -> String? {
        guard var report = try? String(contentsOf: crashURL, encoding: .utf8) else { return nil }
        if let console = try? String(contentsOf: previousConsoleURL, encoding: .utf8) {
            let tail = console.split(separator: "\n").suffix(15).joined(separator: "\n")
            if !tail.isEmpty { report += "\n\nLast console lines:\n" + tail }
        }
        return report
    }

    static func dismiss() {
        try? FileManager.default.removeItem(at: crashURL)
    }
}
