import Foundation
import SQLite3

struct NativeSnapshot {
    let threads: [CodexThreadActivity]
    let hooksObserved: Bool
}

actor NativeActivityReader {
    private let questions = QuestionCache()

    func snapshot() -> NativeSnapshot? {
        guard !Task.isCancelled else { return nil }
        return NativeStateMonitor.read(questions: questions)
    }
}

/// Newer desktop builds no longer run the legacy IPC listener. Read their
/// projected turn metadata, structured questions and read flags instead. Permission
/// requests are sourced from Codex's lifecycle hook.
enum NativeStateMonitor {
    static var codexHome: URL {
        ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }
    static func read(home: URL = codexHome, questions: QuestionCache = QuestionCache()) -> NativeSnapshot? {
        guard let catalog = ReadOnlyDB(home.appendingPathComponent("state_5.sqlite")),
              let history = ReadOnlyDB(home.appendingPathComponent("thread_history_1.sqlite")) else { return nil }
        let hasRollout = catalog.rows("SELECT rollout_path FROM threads LIMIT 0") != nil && history.rows("SELECT rollout_byte_offset FROM thread_turns LIMIT 0") != nil
        let pathColumn = hasRollout ? "rollout_path" : "NULL"
        // Newer catalogs keep the user-visible name separately from the initial title.
        let nameColumn = catalog.rows("SELECT name FROM threads LIMIT 0") == nil ? "NULL" : "name"
        let rows = catalog.rows("SELECT id,title,cwd," + pathColumn + "," + nameColumn + " FROM threads WHERE archived=0 AND attached_thread_parent_id IS NULL AND (agent_path IS NULL OR agent_path='') ORDER BY updated_at DESC LIMIT 500")
        guard let rows else { return nil }
        questions.retain(threads: Set(rows.compactMap { $0[0] }))
        let hasItems = history.rows("SELECT turn_id FROM thread_turns LIMIT 0") != nil && history.rows("SELECT item_json FROM thread_items LIMIT 0") != nil
        let hasRevision = hasItems && history.rows("SELECT next_rollout_ordinal FROM thread_history_projection_state LIMIT 0") != nil
        let turnID = hasItems ? "turn_id" : "NULL"
        let revision = hasRevision ? "(SELECT next_rollout_ordinal FROM thread_history_projection_state WHERE thread_id=?1)" : "NULL"
        let offset = hasRollout ? "rollout_byte_offset" : "NULL"
        let latest = "SELECT status,started_at,completed_at," + turnID + "," + revision + "," + offset + " FROM thread_turns WHERE thread_id=?1 ORDER BY rollout_ordinal DESC LIMIT 1"
        let unread = unreadIDs(home: home)
        let eventDir = home.appendingPathComponent("shiba-peek/events", isDirectory: true)
        let eventFiles = (try? FileManager.default.contentsOfDirectory(at: eventDir, includingPropertiesForKeys: nil)) ?? []
        let hooksObserved = eventFiles.contains { $0.pathExtension == "json" }
        var result: [CodexThreadActivity] = []
        var active: Set<String> = []
        for row in rows {
            guard row.count >= 3, let id = row[0], UUID(uuidString: id) != nil,
                  let turn = history.rows(latest, bindings: [id])?.first,
                  let rawStatus = turn[0] else { continue }
            let started = date(turn[1])
            let completed = date(turn[2])
            var status: CodexActivityStatus
            switch rawStatus {
            case "inProgress": status = .running
            case "completed": status = unread.contains(id) ? .awaitingReview : .idle
            case "failed", "interrupted": status = unread.contains(id) ? .needsReview : .idle
            default: continue
            }
            let questionState: HistoryQuestions
            if let turnID = turn[3], rawStatus == "inProgress" || rawStatus == "completed" {
                questionState = questions.read(thread: id, turn: turnID, revision: turn[4], from: history)
            } else { questionState = HistoryQuestions() }
            var tools = TurnRequests()
            if rawStatus == "inProgress", let current = turn[3], let path = row[3], let start = turn[5].flatMap(UInt64.init) {
                active.insert(id)
                tools = questions.activeTools.read(thread: id, turn: current, path: path, start: start, home: home)
            }
            let needsReply = !questionState.pending.isEmpty || tools.pending.values.contains(.question)
            var needsApproval = tools.pending.values.contains(.permission)
            if needsReply { status = .awaitingFeedback }
            if rawStatus == "inProgress",
               let bytes = try? Data(contentsOf: eventDir.appendingPathComponent(id + ".json")),
               let event = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
               let time = event["updated_at"] as? Double,
               time >= (started?.timeIntervalSince1970 ?? 0) - 2,
               hookApplies(event, to: turn[3], updatedAt: time),
               let pending = event["pending"] as? [String: String], !pending.isEmpty {
                let approvalIDs = Set(event["approval_calls"] as? [String] ?? [])
                needsApproval = needsApproval || pending.contains { call, kind in
                    let correlated = approvalIDs.contains(call) || call.hasPrefix("call_") || call.hasPrefix("call-") || UUID(uuidString: call) != nil
                    return kind == "approval" && correlated && !tools.finished.contains(call)
                }
                if pending.contains(where: { call, kind in
                    (kind == "input" && !tools.finished.contains(call)) || (kind == "inputAsync" && !questionState.calls.contains(call))
                }) { status = .awaitingFeedback }
            }
            if needsApproval { status = .awaitingApproval }
            guard status != .idle else { continue }
            result.append(.init(id: id, title: CodexThreadActivity.displayTitle(name: row[4], title: row[1]), cwd: row[2], status: status,
                                work: nil, turnStartedAt: started, turnCompletedAt: completed, updatedAt: completed ?? started))
        }
        questions.activeTools.retain(active:active)
        result.sort {
            if $0.status.orderingPriority != $1.status.orderingPriority { return $0.status.orderingPriority > $1.status.orderingPriority }
            return ($0.turnStartedAt ?? .distantPast) > ($1.turnStartedAt ?? .distantPast)
        }
        return NativeSnapshot(threads: result, hooksObserved: hooksObserved)
    }

    private static func hookApplies(_ event: [String:Any], to turn: String?, updatedAt: Double) -> Bool {
        if let turn, let eventTurn = event["turn_id"] as? String, !eventTurn.isEmpty { return eventTurn == turn }
        return Date().timeIntervalSince1970 - updatedAt < 21_600
    }

    private static func unreadIDs(home: URL) -> Set<String> {
        // Inspect only the dedicated read-state setting, never drafts or prompts.
        guard let db = ReadOnlyDB(home.appendingPathComponent(".codex-global-state.sqlite")),
              let row = db.rows("SELECT value FROM settings WHERE scope='global' AND key='electron-thread-read-state-v1'")?.first,
              let value = row[0], let bytes = value.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              root["version"] as? Int == 1,
              let identities = root["unreadByIdentity"] as? [String: [String: [String]]] else { return [] }
        return Set(identities.values.flatMap { identity in
            identity.filter { $0.key.hasPrefix("local:") }.values.flatMap { $0 }
        })
    }
    private static func date(_ string: String?) -> Date? {
        guard let string, let value = Double(string), value > 0 else { return nil }
        return Date(timeIntervalSince1970: value > 100_000_000_000 ? value / 1000 : value)
    }
}

final class ReadOnlyDB {
    private var db: OpaquePointer?
    init?(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path),
              sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            return nil
        }
        sqlite3_busy_timeout(db, 100)
    }
    deinit { sqlite3_close(db) }
    func rows(_ sql: String, bindings: [String] = []) -> [[String?]]? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        for (index, binding) in bindings.enumerated() {
            let code = binding.withCString { sqlite3_bind_text(statement, Int32(index+1), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            guard code == SQLITE_OK else { return nil }
        }
        var result: [[String?]] = []
        var code = sqlite3_step(statement)
        while code == SQLITE_ROW {
            result.append((0..<sqlite3_column_count(statement)).map { col in
                sqlite3_column_text(statement, col).map { String(cString: $0) }
            })
            code = sqlite3_step(statement)
        }
        return code == SQLITE_DONE ? result : nil
    }
}
