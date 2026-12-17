import Cocoa

// ─────────────────────────────────────────────────────────────────────────────
// App cleaner.
//
// Dragging an app to the Trash leaves its files behind: settings, caches,
// containers, logs… This module:
//   • uninstalls an app together with all the files that belong to it;
//   • finds leftovers of apps that were removed before.
//
// Everything goes to the Trash, never deleted directly: you can still put a
// file back. Empty the Trash to actually free the space.
// Only your user Library is scanned (~/Library); system folders are left alone.
// ─────────────────────────────────────────────────────────────────────────────

struct InstalledApp: Identifiable, Hashable {
    let url: URL
    let name: String
    let bundleID: String

    var id: String { url.path }
    var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }
}

struct Leftover: Identifiable, Hashable {
    let url: URL
    let location: String   // e.g. "Caches", "Application Support"
    let size: Int64
    /// True when the name is the app's identifier; false when only the app's name matched
    /// (then it is not pre-selected, because another app could use the same name).
    var exactMatch = true

    var id: String { url.path }
    var name: String { url.lastPathComponent }
}

enum AppCleaner {
    /// Folders of ~/Library where apps leave files, with a readable label.
    static let libraryFolders: [(path: String, label: String)] = [
        ("Application Support", "Application Support"),
        ("Application Scripts", "Application Scripts"),
        ("Caches", "Caches"),
        ("Containers", "Containers"),
        ("Group Containers", "Group Containers"),
        ("Preferences", "Preferences"),
        ("Preferences/ByHost", "Preferences"),
        ("Saved Application State", "Saved State"),
        ("Logs", "Logs"),
        ("HTTPStorages", "Web data"),
        ("WebKit", "Web data"),
        ("Cookies", "Cookies"),
        ("LaunchAgents", "Launch agents"),
    ]

    private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    private static var myBundleID: String { Bundle.main.bundleIdentifier ?? "local.notchformac" }

    // MARK: - Installed apps

    /// Apps in /Applications and ~/Applications (Apple's own apps are left out).
    static func installedApps() -> [InstalledApp] {
        let roots = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        var apps: [InstalledApp] = []
        var seen = Set<String>()
        let fm = FileManager.default

        for root in roots {
            guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil,
                                                 options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in enumerator {
                if enumerator.level > 2 { enumerator.skipDescendants(); continue }
                guard url.pathExtension == "app" else { continue }
                enumerator.skipDescendants()
                guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                      !id.hasPrefix("com.apple."), id != myBundleID, seen.insert(url.path).inserted else { continue }
                let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                apps.append(InstalledApp(url: url, name: name, bundleID: id))
            }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Files of one app

    static func leftovers(of app: InstalledApp) -> [Leftover] {
        let id = app.bundleID.lowercased()
        let names = Set([app.name, app.url.deletingPathExtension().lastPathComponent]
            .map { $0.lowercased() }
            .filter { $0.count >= 3 })

        func exact(_ entry: String) -> Bool {
            let stem = stripExtensions(entry.lowercased())
            return stem == id || stem.hasPrefix(id + ".") || stem.hasSuffix("." + id)
        }
        return scan { entry in
            exact(entry) || names.contains(stripExtensions(entry.lowercased()))
        }.map { item in
            var item = item
            item.exactMatch = exact(item.url.lastPathComponent)
            return item
        }
    }

    // MARK: - Leftovers of removed apps

    /// Entries named like an app identifier (com.vendor.app) that belong to no installed app.
    static func orphanedLeftovers() -> [Leftover] {
        var installed = Set(installedApps().map { $0.bundleID.lowercased() })
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { installed.insert(id.lowercased()) }
        }
        // Apps can live elsewhere (Setapp, subfolders…): ask macOS too.
        let vendors = Set(installed.map(vendor(of:)))

        return scan { entry in
            guard let id = bundleIdentifier(in: entry) else { return false }
            if id.hasPrefix("com.apple.") || id == myBundleID.lowercased() { return false }
            if installed.contains(where: { id == $0 || id.hasPrefix($0 + ".") || $0.hasPrefix(id + ".") }) {
                return false
            }
            // Same vendor as an installed app (e.g. a shared updater): keep it, to be safe.
            if vendors.contains(vendor(of: id)) { return false }
            // Last check: does macOS still know an app with this identifier?
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil { return false }
            return true
        }
    }

    // MARK: - Moving to the Trash

    /// Moves the files to the Trash. Returns the ones that could not be moved.
    @discardableResult
    static func moveToTrash(_ urls: [URL]) -> [URL] {
        var failed: [URL] = []
        for url in urls {
            guard isSafeToTrash(url) else { failed.append(url); continue }
            do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
            catch { failed.append(url) }
        }
        return failed
    }

    /// Quits the app, then moves it and the chosen files to the Trash.
    static func uninstall(_ app: InstalledApp, with files: [Leftover]) -> [URL] {
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID) {
            running.terminate()
        }
        Thread.sleep(forTimeInterval: 0.8) // let it quit and save its state
        return moveToTrash([app.url] + files.map(\.url))
    }

    // MARK: - Safety

    /// Last check before anything is moved: only an app bundle in /Applications or
    /// ~/Applications, or an item directly inside one of the scanned ~/Library folders.
    /// Never a system folder, an Apple app, Notch for Mac itself, or a folder itself.
    static func isSafeToTrash(_ url: URL) -> Bool {
        // Resolve the parent folder (not the item: trashing a link only trashes the link).
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        let name = url.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.hasPrefix("com.apple.") else { return false }

        if url.pathExtension == "app" {
            let roots = ["/Applications", home.appendingPathComponent("Applications").path]
            guard roots.contains(where: { parent == $0 || parent.hasPrefix($0 + "/") }) else { return false }
            guard let bundle = Bundle(url: url)?.bundleIdentifier,
                  !bundle.hasPrefix("com.apple."), bundle != myBundleID else { return false }
            return true
        }

        let library = home.appendingPathComponent("Library").resolvingSymlinksInPath().path
        return libraryFolders.contains { folder in
            parent == library + "/" + folder.path
        }
    }

    // MARK: - Helpers

    /// Goes through the library folders and returns the entries accepted by `matches`.
    private static func scan(_ matches: (String) -> Bool) -> [Leftover] {
        let fm = FileManager.default
        var result: [Leftover] = []
        for folder in libraryFolders {
            let root = home.appendingPathComponent("Library").appendingPathComponent(folder.path)
            guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { continue }
            for url in entries where matches(url.lastPathComponent) {
                if folder.path == "Preferences", url.lastPathComponent == "ByHost" { continue }
                result.append(Leftover(url: url, location: folder.label, size: size(of: url)))
            }
        }
        return result.sorted { $0.size > $1.size }
    }

    private static func stripExtensions(_ name: String) -> String {
        var stem = name
        for ext in [".plist", ".savedstate", ".binarycookies", ".lockfile"] where stem.hasSuffix(ext) {
            stem.removeLast(ext.count)
        }
        // ByHost preferences: com.vendor.app.<hardware-uuid>
        if let range = stem.range(of: #"\.[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"#,
                                  options: .regularExpression) {
            stem.removeSubrange(range)
        }
        return stem
    }

    /// "com.vendor.app.plist" → "com.vendor.app"; "ABCDE12345.com.vendor.app" → "com.vendor.app".
    private static func bundleIdentifier(in entry: String) -> String? {
        var stem = stripExtensions(entry.lowercased())
        // Group containers start with a 10-character team ID.
        if let range = stem.range(of: #"^[0-9a-z]{10}\."#, options: .regularExpression),
           stem.range(of: #"^(com|org|net|io|app|dev|co|me|de|fr|uk|us)\."#, options: .regularExpression) == nil {
            stem.removeSubrange(range)
        }
        guard stem.range(of: #"^(com|org|net|io|app|dev|co|me|de|fr|uk|us|ai|tv)\.[a-z0-9_-]+\.[a-z0-9._-]+$"#,
                         options: .regularExpression) != nil else { return nil }
        return stem
    }

    private static func vendor(of id: String) -> String {
        id.split(separator: ".").prefix(2).joined(separator: ".")
    }

    /// Size on disk of a file or folder.
    static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isDirectory != true { return Int64(values.totalFileAllocatedSize ?? 0) }

        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) {
            for case let child as URL in enumerator {
                total += Int64((try? child.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }

    static func formatted(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// State of the "Apps" tab of the settings window.
final class CleanerModel: ObservableObject {
    @Published var apps: [InstalledApp] = []
    @Published var selectedApp: InstalledApp?
    @Published var appFiles: [Leftover] = []
    @Published var orphans: [Leftover] = []
    @Published var checked = Set<String>()
    @Published var busy = false
    @Published var message: String?

    private let queue = DispatchQueue(label: "notchformac.cleaner", qos: .userInitiated)

    func loadApps() {
        busy = true
        queue.async {
            let apps = AppCleaner.installedApps()
            DispatchQueue.main.async {
                self.apps = apps
                self.busy = false
            }
        }
    }

    func select(_ app: InstalledApp?) {
        selectedApp = app
        appFiles = []
        message = nil
        guard let app else { return }
        busy = true
        queue.async {
            let files = AppCleaner.leftovers(of: app)
            DispatchQueue.main.async {
                guard self.selectedApp == app else { return }
                self.appFiles = files
                self.checked = Set(files.filter(\.exactMatch).map(\.id))
                self.busy = false
            }
        }
    }

    func uninstallSelected() {
        guard let app = selectedApp else { return }
        let files = appFiles.filter { checked.contains($0.id) }
        busy = true
        queue.async {
            let failed = AppCleaner.uninstall(app, with: files)
            DispatchQueue.main.async {
                self.busy = false
                self.message = failed.isEmpty
                    ? "\(app.name) and \(files.count) related item(s) were moved to the Trash."
                    : "Some items could not be moved (\(failed.count)). They may need an administrator password: remove them in the Finder."
                self.selectedApp = nil
                self.appFiles = []
                self.loadApps()
            }
        }
    }

    func scanOrphans() {
        busy = true
        orphans = []
        message = nil
        queue.async {
            let found = AppCleaner.orphanedLeftovers()
            DispatchQueue.main.async {
                self.orphans = found
                self.checked = []          // nothing is pre-selected: you choose
                self.busy = false
                if found.isEmpty { self.message = "No leftovers found. Your Library is clean." }
            }
        }
    }

    func trashCheckedOrphans() {
        let chosen = orphans.filter { checked.contains($0.id) }
        busy = true
        queue.async {
            let failed = AppCleaner.moveToTrash(chosen.map(\.url))
            DispatchQueue.main.async {
                let moved = Set(chosen.map(\.url)).subtracting(failed)
                self.orphans.removeAll { moved.contains($0.url) }
                self.checked = []
                self.busy = false
                self.message = failed.isEmpty
                    ? "\(chosen.count) item(s) moved to the Trash."
                    : "\(failed.count) item(s) could not be moved."
            }
        }
    }

    func total(of items: [Leftover]) -> Int64 {
        items.filter { checked.contains($0.id) }.reduce(0) { $0 + $1.size }
    }
}
