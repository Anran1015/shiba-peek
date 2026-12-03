import Foundation
import SQLite3

enum ThreadCatalog {
    /// Seed recent top-level chats after launch; all subsequent state comes from IPC.
    /// Never writes to Codex's database, reads messages, or stores chat content.
    static func recentTargets() -> [DesktopIPCFollowTarget] {
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"]
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex").path
        var db: OpaquePointer?
        guard sqlite3_open_v2(home + "/state_5.sqlite", &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }
        let sql = "SELECT id FROM threads WHERE archived=0 AND attached_thread_parent_id IS NULL AND updated_at > strftime('%s','now')-86400 ORDER BY updated_at DESC LIMIT 40"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var targets: [DesktopIPCFollowTarget] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let raw = sqlite3_column_text(statement, 0) else { continue }
            let id = String(cString: raw)
            guard UUID(uuidString: id) != nil else { continue }
            targets.append(.init(conversationID: id, hostID: "local"))
        }
        return targets
    }
}
