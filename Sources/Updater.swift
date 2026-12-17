import AppKit

/// Checks GitHub for a newer version and installs it in one click.
///
/// Notch for Mac is always built from source on your Mac, so an "update" means:
/// download the newest source code from GitHub, compile it with Apple's Swift
/// compiler, and replace the installed app (exactly what `./install.sh` does).
/// `install.sh` writes the commit it was built from into Info.plist (NFMCommit),
/// which is how the app knows whether GitHub has something newer.
final class Updater: ObservableObject {
    static let shared = Updater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available
        case installing
        case failed(String)
    }

    struct Release: Equatable {
        let sha: String
        let title: String
        let date: Date?
        let commitsAhead: Int?

        var shortSHA: String { String(sha.prefix(7)) }
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var latest: Release?
    @Published private(set) var lastCheck: Date?
    @Published private(set) var progress = ""

    /// GitHub repository the app was installed from, as "owner/name".
    let repository: String
    let branch: String
    /// Commit this copy of the app was built from ("" if unknown).
    let currentCommit: String

    var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }
    var currentShortSHA: String { currentCommit.isEmpty ? "unknown build" : String(currentCommit.prefix(7)) }
    var repositoryURL: URL { URL(string: "https://github.com/\(repository)")! }

    private var timer: Timer?
    private var process: Process?

    private static let checkInterval: TimeInterval = 6 * 3600

    private init() {
        let info = Bundle.main.infoDictionary ?? [:]
        func value(_ key: String) -> String? {
            guard let text = info[key] as? String, !text.isEmpty else { return nil }
            return text
        }
        // Only accept plain "owner/name", a simple branch name and a hex commit:
        // these end up in URLs and in the update script's arguments.
        var repo = value("NFMRepository") ?? ""
        if repo == "alex-menet/scroll-for-mac" { repo = "alex-menet/notch-for-mac" }   // renamed
        repository = repo.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil
            ? repo : "alex-menet/notch-for-mac"
        let branchName = value("NFMBranch") ?? ""
        branch = branchName.range(of: #"^[A-Za-z0-9_./-]+$"#, options: .regularExpression) != nil
            ? branchName : "main"
        let commit = value("NFMCommit") ?? ""
        currentCommit = Self.isCommit(commit) ? commit : ""
    }

    static func isCommit(_ text: String) -> Bool {
        text.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil
    }

    // MARK: - Checking

    /// First check shortly after launch, then every 6 hours (if enabled in the settings).
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            if Prefs.autoCheckUpdates { self?.check() }
        }
        let timer = Timer(timeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            if Prefs.autoCheckUpdates { self?.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func check() {
        guard state != .checking, state != .installing else { return }
        state = .checking

        fetchJSON("repos/\(repository)/commits/\(branch)") { [weak self] json, error in
            guard let self else { return }
            guard let json, let sha = json["sha"] as? String, Self.isCommit(sha) else {
                self.finishCheck(nil, error: error ?? "Unexpected answer from GitHub.")
                return
            }
            let commit = json["commit"] as? [String: Any]
            let message = commit?["message"] as? String ?? ""
            let title = message.split(separator: "\n").first.map(String.init) ?? ""
            let dateText = (commit?["committer"] as? [String: Any])?["date"] as? String
            let date = dateText.flatMap { ISO8601DateFormatter().date(from: $0) }

            // Same commit: nothing to do.
            if sha == self.currentCommit {
                self.finishCheck(Release(sha: sha, title: title, date: date, commitsAhead: 0), error: nil)
                return
            }
            // Unknown build: offer the update.
            if self.currentCommit.isEmpty {
                self.finishCheck(Release(sha: sha, title: title, date: date, commitsAhead: nil), error: nil)
                return
            }
            // Ask GitHub how far behind we are (also handles a local build that is newer).
            self.fetchJSON("repos/\(self.repository)/compare/\(self.currentCommit)...\(sha)") { json, _ in
                let ahead = json?["ahead_by"] as? Int
                self.finishCheck(Release(sha: sha, title: title, date: date, commitsAhead: ahead), error: nil)
            }
        }
    }

    private func finishCheck(_ release: Release?, error: String?) {
        DispatchQueue.main.async {
            self.lastCheck = Date()
            guard let release else {
                self.state = .failed(error ?? "Could not check for updates.")
                return
            }
            self.latest = release
            // ahead_by == 0 means our build already contains the latest commit.
            let newer = release.sha != self.currentCommit && (release.commitsAhead ?? 1) > 0
            self.state = newer ? .available : .upToDate
            if newer { self.announce(release) }
        }
    }

    /// Shows a banner in the notch once per new version.
    private func announce(_ release: Release) {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: Keys.lastAnnouncedUpdate) != release.sha else { return }
        defaults.set(release.sha, forKey: Keys.lastAnnouncedUpdate)

        var body = "Click to see what's new and install it."
        if !release.title.isEmpty { body = "\(release.title) · click to install" }
        let toast = Toast(icon: NSApp.applicationIconImage, title: "Notch for Mac update available",
                          body: body, action: { AppDelegate.shared?.openSettings() })
        NotchModel.shared.show(.toast(toast), seconds: 8)
    }

    private func fetchJSON(_ path: String, completion: @escaping ([String: Any]?, String?) -> Void) {
        guard let url = URL(string: "https://api.github.com/\(path)") else {
            completion(nil, "Invalid repository name: \(repository)")
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("NotchForMac-Updater", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                completion(nil, "No connection to GitHub (\(error.localizedDescription)).")
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                let reason: String
                switch status {
                case 403, 429: reason = "GitHub is limiting requests right now. Try again later."
                case 404: reason = "Repository \(self.repository) not found on GitHub."
                default: reason = "GitHub answered with error \(status)."
                }
                completion(nil, reason)
                return
            }
            completion(json, nil)
        }.resume()
    }

    // MARK: - Installing

    private var supportFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Notch for Mac", isDirectory: true)
    }
    var logURL: URL { supportFolder.appendingPathComponent("update.log") }

    /// Downloads the latest source, builds it and replaces the app.
    /// `install.sh` quits this app and opens the new one when it is done.
    func install() {
        guard state != .installing else { return }
        // Always install an exact commit that GitHub reported, never a moving branch.
        guard let target = latest?.sha, Self.isCommit(target) else {
            state = .failed("Check for updates first.")
            return
        }

        let fm = FileManager.default
        try? fm.createDirectory(at: supportFolder, withIntermediateDirectories: true)
        let scriptURL = supportFolder.appendingPathComponent("update.sh")
        // The update runs in a separate process AFTER this app has quit:
        //   1. this app switches off its keyboard/scroll hook and quits;
        //   2. the script waits until it is really gone;
        //   3. it downloads, builds and installs the new version, then opens it.
        // So no part of the old app is ever running while the Mac compiles and
        // swaps the app, and the keyboard and mouse are never held by it.
        let script = """
        #!/bin/bash
        # Written by Notch for Mac to update itself. Safe to delete.
        set -uo pipefail
        export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        REPO="$1"
        REF="$2"
        APP_PID="$3"
        APP_PATH="$4"

        notify() {
            /usr/bin/osascript -e "display notification \\"$1\\" with title \\"Notch for Mac\\"" >/dev/null 2>&1 || true
        }
        fail() {
            echo "ERROR: $1"
            notify "Update failed: $1 The previous version was reopened."
            [ -d "$APP_PATH" ] && open "$APP_PATH"
            exit 1
        }

        # 1. Wait for the running app to quit (at most 15 s, then force it).
        for _ in $(seq 1 75); do
            kill -0 "$APP_PID" 2>/dev/null || break
            sleep 0.2
        done
        kill -9 "$APP_PID" 2>/dev/null || true
        notify "Updating… the app will reopen in about a minute."

        command -v swiftc >/dev/null 2>&1 || fail "Swift compiler not found (run: xcode-select --install)."
        WORK="$(mktemp -d)"
        trap 'rm -rf "$WORK"' EXIT

        # 2. Download the exact version reported by GitHub.
        echo "Downloading the new version…"
        curl -fsSL --proto '=https' --tlsv1.2 --max-time 300 \\
            "https://github.com/${REPO}/archive/${REF}.tar.gz" -o "$WORK/source.tar.gz" \\
            || fail "Download failed."
        tar -xzf "$WORK/source.tar.gz" -C "$WORK" || fail "Could not unpack the download."
        SOURCE="$(find "$WORK" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
        case "$SOURCE" in
            *"$REF") ;;
            *) fail "The downloaded archive is not the expected version." ;;
        esac

        # 3. Build and install (install.sh opens the new app at the end).
        echo "Building… (about a minute)"
        cd "$SOURCE" || fail "Source folder missing."
        NFM_COMMIT="$REF" NFM_REPOSITORY="$REPO" bash ./install.sh < /dev/null || fail "The build failed (see update.log)."
        echo "Done."
        """
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
            fm.createFile(atPath: logURL.path, contents: nil)
            let log = try FileHandle(forWritingTo: logURL)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [scriptURL.path, repository, target,
                                 String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = log
            process.standardError = log
            state = .installing
            progress = "Quitting to install the update…"
            try process.run()
            self.process = process

            // Hand the keyboard, mouse and scroll wheel back to macOS right away,
            // then quit so the update can run without this app.
            EventTap.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
        } catch {
            state = .failed("Could not start the update: \(error.localizedDescription)")
        }
    }

    func revealLog() {
        NSWorkspace.shared.activateFileViewerSelecting([logURL])
    }
}
