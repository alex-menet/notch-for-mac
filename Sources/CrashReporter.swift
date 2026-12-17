import Foundation
import MachO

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
        imageBase = UInt(bitPattern: _dyld_get_image_header(0))

        // Run the handler on its own stack, so even a stack overflow is reported.
        let altSize = 128 * 1024
        var alt = stack_t(ss_sp: UnsafeMutableRawPointer.allocate(byteCount: altSize, alignment: 16),
                          ss_size: altSize, ss_flags: 0)
        sigaltstack(&alt, nil)

        for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE] {
            var action = sigaction()
            action.__sigaction_u.__sa_sigaction = { number, info, context in
                // The faulting instruction is not in the normal call stack: read it from the context.
                var pc: UInt = 0
                if let context {
                    let uc = context.assumingMemoryBound(to: ucontext_t.self)
                    if let mc = uc.pointee.uc_mcontext {
                        #if arch(arm64)
                        pc = UInt(mc.pointee.__ss.__pc)
                        #else
                        pc = UInt(mc.pointee.__ss.__rip)
                        #endif
                    }
                }
                let address = info.map { UInt(bitPattern: $0.pointee.si_addr) } ?? 0
                CrashReporter.write(kind: "Signal \(number)",
                                    detail: String(format: "Crashed at 0x%lx, bad address 0x%lx", pc, address),
                                    stack: Thread.callStackSymbols)
                signal(number, SIG_DFL)
                raise(number)
            }
            action.sa_flags = SA_SIGINFO | SA_ONSTACK
            sigaction(sig, &action, nil)
        }
    }

    /// Where the app's code was loaded, used to turn addresses into function names.
    private static var imageBase: UInt = 0

    private static func write(kind: String, detail: String = "", stack: [String]) {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let commit = (Bundle.main.infoDictionary?["NFMCommit"] as? String).map { String($0.prefix(7)) } ?? "?"
        var text = "Notch for Mac \(version) (\(commit)) crashed on \(Date())\n"
        text += "Doing: \(breadcrumb)\n\(kind)\n"
        if !detail.isEmpty { text += detail + "\n" }
        text += String(format: "Image: 0x%lx\n\n", imageBase)
        text += stack.prefix(40).joined(separator: "\n")
        try? text.write(to: crashURL, atomically: false, encoding: .utf8)
    }

    /// Adds real function names to a report with atos (part of the command line
    /// tools), as long as the app that crashed is still the one installed.
    private static func symbolicate(_ report: String) -> String? {
        guard !report.contains("\nSymbols:\n"),
              let commit = (Bundle.main.infoDictionary?["NFMCommit"] as? String).map({ String($0.prefix(7)) }),
              report.contains("(\(commit))"),
              let imageLine = report.split(separator: "\n").first(where: { $0.hasPrefix("Image: 0x") }),
              let executable = Bundle.main.executablePath,
              FileManager.default.isExecutableFile(atPath: "/usr/bin/atos") else { return nil }
        let image = String(imageLine.dropFirst("Image: ".count))

        var addresses: [String] = []
        for line in report.split(separator: "\n") {
            if line.hasPrefix("Crashed at "), let word = line.split(separator: " ").dropFirst(2).first {
                addresses.append(String(word).trimmingCharacters(in: CharacterSet(charactersIn: ",")))
            } else if line.contains(" NotchForMac "),
                      let word = line.split(separator: " ").first(where: { $0.hasPrefix("0x") }) {
                addresses.append(String(word))
            }
        }
        guard !addresses.isEmpty else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/atos")
        process.arguments = ["-o", executable, "-l", image] + addresses.prefix(30)
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        if done.wait(timeout: .now() + 10) == .timedOut { process.terminate(); return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        guard let names = String(data: data, encoding: .utf8), !names.isEmpty else { return nil }
        let lines = zip(addresses, names.split(separator: "\n")).map { "\($0)  \($1)" }
        return report + "\n\nSymbols:\n" + lines.joined(separator: "\n")
    }

    /// Runs once at launch, in the background: makes the pending report readable.
    static func symbolicatePending() {
        DispatchQueue.global(qos: .utility).async {
            guard let report = try? String(contentsOf: crashURL, encoding: .utf8),
                  let better = symbolicate(report) else { return }
            try? better.write(to: crashURL, atomically: true, encoding: .utf8)
        }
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
