import Foundation

/// Reads the standalone desktop app's index first. CLI sessions share the event
/// directory and must never be discovered merely by enumerating that directory.
actor CopilotActivityReader {
    private let home: URL
    private var cursors: [String: EventCursor] = [:]
    private var indexDB: ReadOnlyDB?
    private var indexInode: UInt64?
    private var indexVersion: String?
    private var cachedSince: Date?
    private var cachedIndex: Index?
    private var baseline: Date?
    private var firstObservation: Date?

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".copilot")) {
        self.home = home
    }

    nonisolated static func sessionURL(for id: String) -> URL? {
        guard let uuid = UUID(uuidString: id), uuid.uuidString.lowercased() == id.lowercased() else { return nil }
        return URL(string: "ghapp://sessions/" + uuid.uuidString.lowercased())
    }

    func snapshot(completedSince: Date? = nil) -> [CodexThreadActivity]? {
        let observation = firstObservation ?? Date()
        let since = completedSince ?? observation
        guard !Task.isCancelled, let index = readIndex(since: since) else { return nil }
        firstObservation = observation
        if since != baseline { cursors.removeAll(); baseline = since }
        var rows: [CodexThreadActivity] = []
        var retained: Set<String> = []
        for session in index.sessions {
            guard !Task.isCancelled else { return nil }
            guard let id = session[0], Self.sessionURL(for: id) != nil else { continue }
            let activity = index.activities[id] ?? AppActivity()
            let updated = Self.date(session[4])
            let running = session[2] == "1" && session[3] != "1"
            let asking = activity.latestKind == "agent_asking" && session[3] != "1"
            guard running || asking || max(updated ?? .distantPast, activity.latestTime ?? .distantPast) >= since || cursors[id] != nil else { continue }
            retained.insert(id)
            let title = CodexThreadActivity.displayTitle(name: nil, title: session[1])
            var cursor = cursors.removeValue(forKey: id) ?? EventCursor()
            let caughtUp = cursor.update(directory: home.appendingPathComponent("session-state"), id: id, since: since)
            cursors[id] = cursor
            let state = cursor.state
            var status: CodexActivityStatus?
            if caughtUp, (running || asking), let started = state.start, !state.terminated,
               running || (activity.latestTime ?? .distantPast) >= started {
                if !state.questions.isEmpty { status = .awaitingFeedback }
                else if !state.approvals.isEmpty { status = .awaitingApproval }
            }
            if caughtUp, !running, session[3] != "1", activity.latestKind == "agent_error",
               let error = state.failure, error >= since, let started = state.start,
               let reported = activity.latestTime, reported >= started { status = .needsReview }
            if status == nil && running { status = .running }
            if let status {
                rows.append(.init(id: id, title: title, cwd: nil, status: status, work: nil,
                                  turnStartedAt: state.start, turnCompletedAt: nil, updatedAt: updated))
            }
            if caughtUp, let completion = state.latestCompletion(idles: activity.idles,
                                                                allowCurrent: !running && session[3] != "1" && activity.latestKind == "agent_idle",
                                                                since: since) {
                rows.append(.init(id: id, title: title, cwd: nil, status: .awaitingReview, work: nil,
                                  turnStartedAt: completion.start, turnCompletedAt: completion.end,
                                  updatedAt: completion.end, completionTurnID: completion.key))
            }
        }
        cursors = cursors.filter { retained.contains($0.key) }
        return rows.sorted {
            if $0.status.orderingPriority != $1.status.orderingPriority { return $0.status.orderingPriority > $1.status.orderingPriority }
            if $0.updatedAt == $1.updatedAt { return $0.id < $1.id }
            return ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast)
        }
    }

    private struct AppActivity {
        var latestKind: String?
        var latestTime: Date?
        var idles: [Date] = []
    }

    private struct Index {
        let sessions: [[String?]]
        let activities: [String: AppActivity]
    }

    private func readIndex(since: Date) -> Index? {
        let path = home.appendingPathComponent("data.db")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path.path),
              let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value else { return nil }
        if indexDB == nil || indexInode != inode {
            indexDB = ReadOnlyDB(path); indexInode = inode; cachedIndex = nil
            cursors.removeAll()
        }
        guard let db = indexDB, let version = db.rows("PRAGMA data_version")?.first?.first ?? nil else { return nil }
        if version == indexVersion, cachedSince == since, let cachedIndex { return cachedIndex }
        guard db.rows("BEGIN") != nil else { return nil }
        defer { _ = db.rows("END") }
        let cutoff = since.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        guard let sessions = db.rows("SELECT id,title,is_running,was_interrupted,updated_at FROM sessions WHERE execution_location='local' AND archived_at IS NULL"),
              let latest = db.rows("""
                SELECT session_id,activity_type,created_at FROM (
                    SELECT session_id,activity_type,created_at,ROW_NUMBER() OVER (PARTITION BY session_id ORDER BY created_at DESC,id DESC) AS seq
                    FROM activity_items WHERE activity_type IN ('agent_idle','agent_asking','agent_error')
                ) WHERE seq=1
                """),
              let recentIdles = db.rows("SELECT session_id,created_at FROM activity_items WHERE activity_type='agent_idle' AND created_at>=? ORDER BY created_at", bindings: [cutoff]) else { return nil }
        var activities: [String: AppActivity] = [:]
        for row in latest {
            guard let id = row[0] else { continue }
            activities[id] = AppActivity(latestKind: row[1], latestTime: Self.date(row[2]))
        }
        for row in recentIdles {
            guard let id = row[0], let when = Self.date(row[1]) else { continue }
            activities[id, default: AppActivity()].idles.append(when)
        }
        let index = Index(sessions: sessions, activities: activities)
        cachedIndex = index; cachedSince = since; indexVersion = version
        return index
    }

    fileprivate nonisolated static func date(_ string: String?) -> Date? {
        guard let string else { return nil }
        return (try? Date(string, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(string, strategy: .iso8601))
    }
}

/// Codable deliberately has no fields for prompt text, assistant content, tool
/// arguments or results. The only display string comes from the app's title column.
private struct Event: Decodable {
    let type: String
    let timestamp: String
    let id: String?
    let agentId: String?
    let data: Meta?
    struct Meta: Decodable {
        let interactionId: String?
        let turnId: String?
        let toolCallId: String?
        let toolName: String?
        let requestId: String?
        let phase: String?
        let success: Bool?
        let toolRequests: Requests?
    }
    struct Requests: Decodable {
        let empty: Bool
        init(from decoder: Decoder) throws { empty = try decoder.unkeyedContainer().isAtEnd }
    }
}

private struct Completion {
    let key: String
    let start: Date
    let end: Date
    var until: Date?
}

private struct EventState {
    var start: Date?
    var interaction: String?
    var approvals: Set<String> = []
    var questions: Set<String> = []
    var terminated = false
    var failure: Date?
    private var finalTurn: String?
    private var lastAnswer: Completion?
    private var previousAnswers: [Completion] = []
    private var explicit: Completion?

    mutating func apply(_ event: Event, since: Date) {
        guard event.agentId == nil, let when = CopilotActivityReader.date(event.timestamp) else { return }
        let data = event.data
        switch event.type {
        case "user.message":
            // Some desktop versions write the same user interaction twice.
            if let id = data?.interactionId, interaction == id { return }
            if var lastAnswer { lastAnswer.until = when; previousAnswers.append(lastAnswer) }
            interaction = data?.interactionId ?? event.id
            start = when; terminated = false; failure = nil; clearPending()
        case "abort", "session.error":
            failure = event.type == "session.error" && start != nil ? when : nil
            terminated = true; clearPending()
        case "permission.requested":
            if !terminated, start != nil, let key = data?.requestId { approvals.insert(key) }
        case "permission.completed":
            if let key = data?.requestId { approvals.remove(key) }
        case "tool.execution_start":
            lastAnswer = nil; finalTurn = nil
            if !terminated, start != nil, data?.toolName == "ask_user", let key = data?.toolCallId { questions.insert(key) }
        case "tool.execution_complete":
            if let key = data?.toolCallId { questions.remove(key) }
        case "assistant.turn_start":
            finalTurn = nil; lastAnswer = nil
        case "assistant.message":
            guard !terminated else { return }
            let final = data?.phase == "final_answer" || data?.phase == nil
            finalTurn = final && data?.toolRequests?.empty == true ? data?.turnId : nil
        case "assistant.turn_end":
            guard !terminated, let finalTurn, data?.turnId == finalTurn, let start, let key = interaction,
                  approvals.isEmpty, questions.isEmpty, when >= since else { return }
            lastAnswer = Completion(key: key, start: start, end: when)
        case "session.task_complete":
            if !terminated, data?.success == true, let start, let key = interaction, when >= since {
                explicit = Completion(key: key, start: start, end: when)
            }
            failure = nil; terminated = true; clearPending()
        default: break
        }
    }

    private mutating func clearPending() {
        approvals.removeAll(); questions.removeAll(); finalTurn = nil; lastAnswer = nil
    }

    func latestCompletion(idles: [Date], allowCurrent: Bool, since: Date) -> Completion? {
        var latest = explicit
        var candidates = previousAnswers
        if allowCurrent, let lastAnswer { candidates.append(lastAnswer) }
        for answer in candidates.reversed() {
            guard answer.end >= since, answer.end > (latest?.end ?? .distantPast) else { continue }
            if idles.contains(where: { $0 >= answer.end && $0 < (answer.until ?? .distantFuture) }) {
                latest = answer; break
            }
        }
        return latest
    }
}

private struct EventCursor {
    var state = EventState()
    private var fileID: UInt64?
    private var offset: UInt64 = 0
    private var fragment = Data()
    private var skipping = false
    private var lastModification: Date?

    mutating func update(directory: URL, id: String, since: Date) -> Bool {
        let root = directory.resolvingSymlinksInPath().standardizedFileURL
        let url = root.appendingPathComponent(id).appendingPathComponent("events.jsonl")
        guard url.resolvingSymlinksInPath().standardizedFileURL.path == url.path,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), attrs[.type] as? FileAttributeType == .typeRegular,
              let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value, let size = (attrs[.size] as? NSNumber)?.uint64Value else {
            self = EventCursor(); return false
        }
        let modified = attrs[.modificationDate] as? Date
        if inode != fileID || size < offset || (size == offset && modified != lastModification) { self = EventCursor(); fileID = inode }
        lastModification = modified
        if size == offset { return true }
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        do {
            try file.seek(toOffset: offset)
            let end = min(size, offset + 8 * 1024 * 1024)
            while offset < end {
                guard !Task.isCancelled, let block = try file.read(upToCount: Int(min(end - offset, 128 * 1024))), !block.isEmpty else { return false }
                var left = block.startIndex
                while left < block.endIndex {
                    let newline = block[left...].firstIndex(of: 10)
                    let right = newline ?? block.endIndex
                    if !skipping {
                        if fragment.count + right - left <= 8 * 1024 * 1024 { fragment.append(block[left..<right]) }
                        else { fragment.removeAll(); skipping = true }
                    }
                    guard let newline else { break }
                    if !skipping, let event = try? JSONDecoder().decode(Event.self, from: fragment) { state.apply(event, since: since) }
                    skipping = false; fragment.removeAll(keepingCapacity: fragment.count < 64 * 1024); left = newline + 1
                }
                offset += UInt64(block.count)
            }
            return offset == size
        } catch { return false }
    }
}
