import Cocoa
import Contacts
import SQLite3

// ─────────────────────────────────────────────────────────────────────────────
// Optional notifications in the notch (off by default: the regular macOS
// banners keep working either way).
//
// macOS does not let any app read other apps' notifications, so two allowed
// sources are used:
//   1. the red badges of the Dock (Messages 2, Mail 5, WhatsApp 1…),
//      read through Accessibility (the same permission as for scrolling);
//   2. optionally, the CONTENT of iMessages/SMS, read from the local
//      database of the Messages app. This needs "Full Disk Access".
// Everything stays on your Mac.
// ─────────────────────────────────────────────────────────────────────────────

struct DockBadge: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let label: String
    let appURL: URL?

    var icon: NSImage? { appURL.map { NSWorkspace.shared.icon(forFile: $0.path) } }
}

final class BadgeMonitor: ObservableObject {
    static let shared = BadgeMonitor()

    @Published private(set) var badges: [DockBadge] = []
    private var timer: Timer?
    private var firstRead = true
    private var reading = false

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in self?.poll() }
        poll()
    }

    private func poll() {
        guard Prefs.notificationsEnabled, AXIsProcessTrusted() else {
            if !badges.isEmpty { badges = [] }
            firstRead = true
            return
        }
        guard !reading else { return }
        reading = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fresh = Self.readDockBadges()   // AX calls: never on the main thread
            DispatchQueue.main.async {
                self?.reading = false
                self?.process(fresh)
            }
        }
    }

    private func process(_ fresh: [DockBadge]) {
        guard Prefs.notificationsEnabled else { return }
        let old = Dictionary(badges.map { ($0.name, $0.label) }, uniquingKeysWith: { first, _ in first })

        if !firstRead && Prefs.showBadgeToasts {
            for badge in fresh where Self.isIncrease(from: old[badge.name], to: badge.label) {
                // If iMessage content is already shown, no need for a second alert.
                let isMessages = badge.appURL?.lastPathComponent == "Messages.app"
                if isMessages && MessagesMonitor.shared.status == .active { continue }

                let body: String
                if let count = Int(badge.label) {
                    body = count == 1 ? "1 new notification" : "\(count) unread notifications"
                } else {
                    body = "New notification"
                }
                NotchModel.shared.show(.toast(Toast(icon: badge.icon, title: badge.name,
                                                    body: body, appURL: badge.appURL)),
                                       seconds: Prefs.toastDuration)
            }
        }
        firstRead = false
        if fresh != badges { badges = fresh }
    }

    private static func isIncrease(from old: String?, to new: String) -> Bool {
        guard let old else { return true }
        if old == new { return false }
        if let o = Int(old), let n = Int(new) { return n > o }
        return true
    }

    /// Walks the Dock icons and collects their badges.
    static func readDockBadges() -> [DockBadge] {
        guard let dock = NSRunningApplication
                .runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [] }
        let axDock = AXUIElementCreateApplication(dock.processIdentifier)

        var result: [DockBadge] = []
        for list in AX.children(of: axDock) {
            for item in AX.children(of: list) {
                guard AX.string(item, kAXSubroleAttribute) == "AXApplicationDockItem",
                      let label = AX.string(item, "AXStatusLabel"), !label.isEmpty,
                      let name = AX.string(item, kAXTitleAttribute) else { continue }
                let url = AX.value(item, kAXURLAttribute) as? URL
                result.append(DockBadge(name: name, label: label, appURL: url))
            }
        }
        return result
    }
}

// MARK: - iMessage / SMS content

final class MessagesMonitor: ObservableObject {
    static let shared = MessagesMonitor()

    enum Status { case off, noAccess, active }
    @Published private(set) var status: Status = .off

    private var db: OpaquePointer?
    private var lastRowID: Int64 = 0
    private var timer: Timer?

    private var databasePath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Messages/chat.db").path
    }

    /// Call when the setting changes.
    func refresh() {
        let wanted = Prefs.showMessageContent
        if wanted && status == .off {
            timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.poll() }
            openDatabase()
        } else if !wanted && status != .off {
            timer?.invalidate()
            timer = nil
            closeDatabase()
            status = .off
        }
    }

    private func openDatabase() {
        closeDatabase()
        var handle: OpaquePointer?
        guard sqlite3_open_v2(databasePath, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let handle else {
            sqlite3_close(handle)
            status = .noAccess
            return
        }
        db = handle
        guard let maxID = queryMaxRowID() else {
            closeDatabase()
            status = .noAccess // macOS refused: Full Disk Access is missing
            return
        }
        lastRowID = maxID
        status = .active
    }

    private func closeDatabase() {
        if let db { sqlite3_close(db) }
        db = nil
    }

    private func queryMaxRowID() -> Int64? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT IFNULL(MAX(ROWID), 0) FROM message", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    private func poll() {
        if status == .noAccess { openDatabase() } // retry in case access was just granted
        guard status == .active, db != nil else { return }

        let sql = """
        SELECT m.ROWID, m.text, m.attributedBody, h.id
        FROM message m LEFT JOIN handle h ON m.handle_id = h.ROWID
        WHERE m.ROWID > ? AND m.is_from_me = 0 AND m.item_type = 0
              AND m.associated_message_type = 0
        ORDER BY m.ROWID
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        sqlite3_bind_int64(stmt, 1, lastRowID)

        var newMessages: [(sender: String, text: String)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            lastRowID = max(lastRowID, sqlite3_column_int64(stmt, 0))

            var text: String?
            if let cText = sqlite3_column_text(stmt, 1) {
                text = String(cString: cText)
            }
            if (text ?? "").isEmpty, let blob = sqlite3_column_blob(stmt, 2) {
                let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 2)))
                text = Self.decodeAttributedBody(data)
            }
            let handle = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? "Unknown"
            let cleaned = (text ?? "").replacingOccurrences(of: "\u{FFFC}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            newMessages.append((sender: handle, text: cleaned.isEmpty ? "📎 Attachment" : cleaned))
        }

        guard let last = newMessages.last else { return }
        let messagesURL = URL(fileURLWithPath: "/System/Applications/Messages.app")
        let sender = ContactNames.name(for: last.sender) ?? last.sender
        let body = newMessages.count > 1 ? "\(last.text)  (+\(newMessages.count - 1))" : last.text
        NotchModel.shared.show(.toast(Toast(icon: NSWorkspace.shared.icon(forFile: messagesURL.path),
                                            title: sender, body: body, appURL: messagesURL)),
                               seconds: max(Prefs.toastDuration, 5))
    }

    /// Recent messages store their text in a binary Apple format ("typedstream").
    /// The string right after the "NSString" marker is extracted.
    static func decodeAttributedBody(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        let marker = Array("NSString".utf8)
        guard bytes.count > marker.count,
              let start = (0...(bytes.count - marker.count)).first(where: {
                  Array(bytes[$0..<$0 + marker.count]) == marker
              }) else { return nil }

        var i = start + marker.count + 5
        guard i < bytes.count else { return nil }
        var length = Int(bytes[i])
        i += 1
        if length == 0x81, i + 1 < bytes.count {
            length = Int(bytes[i]) | (Int(bytes[i + 1]) << 8)
            i += 2
        } else if length == 0x82, i + 3 < bytes.count {
            length = Int(bytes[i]) | (Int(bytes[i + 1]) << 8) | (Int(bytes[i + 2]) << 16) | (Int(bytes[i + 3]) << 24)
            i += 4
        }
        guard length > 0, i + length <= bytes.count else { return nil }
        return String(bytes: bytes[i..<i + length], encoding: .utf8)
    }
}

/// Replaces a phone number or email with the contact's name (if allowed).
enum ContactNames {
    private static let store = CNContactStore()
    private static var cache: [String: String] = [:]

    static var isAuthorized: Bool { CNContactStore.authorizationStatus(for: .contacts) == .authorized }

    static func requestAccess() {
        store.requestAccess(for: .contacts) { _, _ in }
    }

    static func name(for handle: String) -> String? {
        guard Prefs.useContactNames, isAuthorized else { return nil }
        if let cached = cache[handle] { return cached }

        let predicate: NSPredicate = handle.contains("@")
            ? CNContact.predicateForContacts(matchingEmailAddress: handle)
            : CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: handle))
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey] as [CNKeyDescriptor]
        guard let contact = (try? store.unifiedContacts(matching: predicate, keysToFetch: keys))?.first else {
            return nil
        }
        let full = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
        let name = full.isEmpty ? contact.nickname : full
        guard !name.isEmpty else { return nil }
        cache[handle] = name
        return name
    }
}
