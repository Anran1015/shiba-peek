import Foundation

enum CodexActivityProjectionUpdate {
    case ignored
    case updated
    case requiresResync
    case archived(conversationID: String)
}

final class CodexActivityProjection {
    private struct ObservedTurnTiming {
        let startedAt: Date
        var completedAt: Date?
    }

    private var states: [String: [String: Any]] = [:]
    private var revisions: [String: Int] = [:]
    private var pendingUnreadStates: [String: Bool] = [:]
    private var observedTimings: [String: ObservedTurnTiming] = [:]
    private let completedSince: Date?
    private var runningTurns: [String:Set<String>] = [:]
    private var successes: [String:[String:CodexThreadActivity]] = [:]
    private let now: () -> Date

    init(completedSince: Date? = nil, now: @escaping () -> Date = Date.init) {
        self.completedSince = completedSince
        self.now = now
    }

    var activities: [CodexThreadActivity] {
        let current = states.map(projectedActivity).filter { row in
            guard row.status != .idle else { return false }
            guard row.status == .awaitingReview, let turn = row.completionTurnID else { return true }
            return successes[row.id]?[turn] == nil
        }
        return (current + successes.values.flatMap { $0.values }).sorted(by: Self.precedes)
    }

    /// IPC supplies the current state; SQLite can recover successful turns missed
    /// during disconnection or omitted from a compact IPC snapshot.
    func activities(includingNativeCompletions native: [CodexThreadActivity]) -> [CodexThreadActivity] {
        let live = activities
        var known: [String:Set<String>] = [:]
        for row in live where row.status == .awaitingReview {
            if let key = row.completionTurnID { known[row.id,default:[]].insert(key) }
        }
        let supplemental = native.filter { row in
            guard row.status == .awaitingReview, let key = row.completionTurnID, known[row.id]?.contains(key) != true else { return false }
            if let state = states[row.id] {
                let current = CodexActivityParser.activity(conversationID:row.id,state:state)
                let turns = CodexActivityParser.turnSummaries(in:state)
                if let matching = turns.first(where:{ $0.id == key }), matching.status != "completed" { return false }
                if current.status.requiresAttention, turns.max(by:{ $0.sortKey < $1.sortKey })?.id == key { return false }
            }
            return true
        }
        return (live + supplemental).sorted(by:Self.precedes)
    }

    func apply(
        method: String,
        params: [String: Any]
    ) -> CodexActivityProjectionUpdate {
        switch method {
        case "thread-stream-state-changed":
            return applyStateChange(params)
        case "thread-read-state-changed":
            return applyReadStateChange(params)
        case "thread-archived":
            guard let conversationID = params["conversationId"] as? String else {
                return .ignored
            }
            remove(conversationID: conversationID)
            return .archived(conversationID: conversationID)
        default:
            return .ignored
        }
    }

    func retainUnreadActivities() {
        states = states.filter { conversationID, state in
            CodexActivityParser.activity(
                conversationID: conversationID,
                state: state
            ).status == .awaitingReview || CodexActivityParser.activity(
                conversationID: conversationID, state: state
            ).status == .needsReview
        }
        let retainedIDs = Set(states.keys)
        // Reconnecting clients negotiate a new stream. Retained unread rows are
        // display data, not a valid base for patches from the next connection.
        revisions.removeAll()
        pendingUnreadStates = pendingUnreadStates.filter { $0.value }
        observedTimings = observedTimings.filter {
            retainedIDs.contains($0.key)
        }
    }

    private func applyStateChange(
        _ params: [String: Any]
    ) -> CodexActivityProjectionUpdate {
        guard
            let conversationID = params["conversationId"] as? String,
            let change = params["change"] as? [String: Any],
            let revision = (change["revision"] as? NSNumber)?.intValue,
            let changeType = change["type"] as? String
        else {
            return .ignored
        }

        if let prior = revisions[conversationID], revision <= prior { return .ignored }
        switch changeType {
        case "snapshot":
            guard var state = change["conversationState"] as? [String: Any] else {
                return .ignored
            }
            if let hasUnreadTurn = pendingUnreadStates.removeValue(
                forKey: conversationID
            ) {
                state["hasUnreadTurn"] = hasUnreadTurn
            }
            states[conversationID] = state
            revisions[conversationID] = revision
            updateTiming(for: conversationID)
            return .updated

        case "patches":
            guard
                revisions[conversationID] != nil,
                var state = states[conversationID],
                let patches = change["patches"] as? [[String: Any]]
            else {
                return .requiresResync
            }

            if let baseRevision = (change["baseRevision"] as? NSNumber)?.intValue,
               let currentRevision = revisions[conversationID],
               baseRevision != currentRevision {
                return .requiresResync
            }

            var root: Any = state
            for patch in patches {
                guard JSONPatchApplier.apply(patch, to: &root) else {
                    return .requiresResync
                }
            }

            guard let patchedState = root as? [String: Any] else {
                return .requiresResync
            }
            state = patchedState
            states[conversationID] = state
            revisions[conversationID] = revision
            updateTiming(for: conversationID)
            return .updated

        default:
            return .ignored
        }
    }

    private func applyReadStateChange(
        _ params: [String: Any]
    ) -> CodexActivityProjectionUpdate {
        guard let conversationID = params["conversationId"] as? String,
              let hasUnreadTurn = params["hasUnreadTurn"] as? Bool
        else {
            return .ignored
        }

        guard var state = states[conversationID] else {
            pendingUnreadStates[conversationID] = hasUnreadTurn
            return .ignored
        }

        state["hasUnreadTurn"] = hasUnreadTurn
        states[conversationID] = state
        updateTiming(for: conversationID)
        return .updated
    }

    private func projectedActivity(
        conversationID: String,
        state: [String: Any]
    ) -> CodexThreadActivity {
        let activity = CodexActivityParser.activity(
            conversationID: conversationID,
            state: state
        )
        guard let timing = observedTimings[conversationID] else {
            return activity
        }

        return CodexThreadActivity(
            id: activity.id,
            title: activity.title,
            cwd: activity.cwd,
            status: activity.status,
            work: activity.work,
            turnStartedAt: activity.turnStartedAt ?? timing.startedAt,
            turnCompletedAt: activity.status == .awaitingReview
                ? (activity.turnCompletedAt ?? timing.completedAt)
                : nil,
            updatedAt: activity.updatedAt,
            completionTurnID: activity.completionTurnID
        )
    }

    private func updateTiming(for conversationID: String) {
        guard let state = states[conversationID] else { return }
        let activity = CodexActivityParser.activity(
            conversationID: conversationID,
            state: state
        )

        observeSuccesses(thread: conversationID, state: state, current: activity)

        switch activity.status {
        case .running, .awaitingFeedback, .awaitingApproval:
            if let startedAt = activity.turnStartedAt {
                observedTimings[conversationID] = ObservedTurnTiming(
                    startedAt: startedAt,
                    completedAt: nil
                )
            }

        case .awaitingReview, .needsReview:
            if var timing = observedTimings[conversationID],
               timing.completedAt == nil {
                timing.completedAt = now()
                observedTimings[conversationID] = timing
            }

        case .idle:
            if var timing = observedTimings[conversationID],
               timing.completedAt == nil {
                timing.completedAt = now()
                observedTimings[conversationID] = timing
            }
        }
    }

    private func observeSuccesses(thread: String, state: [String:Any], current: CodexThreadActivity) {
        guard let since = completedSince else { return }
        let turns = CodexActivityParser.turnSummaries(in:state)
        let latest = turns.max(by:{ $0.sortKey < $1.sortKey })?.id
        var running = runningTurns[thread] ?? []
        var saved = successes[thread] ?? [:]
        for turn in turns {
            if turn.status == "inProgress" { running.insert(turn.id); saved[turn.id] = nil; continue }
            if turn.status != "completed" { running.remove(turn.id); saved[turn.id] = nil; continue }
            if (current.status == .awaitingApproval || current.status == .awaitingFeedback) && latest == turn.id {
                saved[turn.id] = nil
                continue
            }
            let observed = running.remove(turn.id) != nil
            let end = turn.completedAt ?? saved[turn.id]?.turnCompletedAt ?? (observed ? now() : nil)
            let eligible = (end ?? turn.startedAt ?? .distantPast) >= since
            let unread = current.status == .awaitingReview && current.completionTurnID == turn.id
            guard eligible || unread || saved[turn.id] != nil else { continue }
            saved[turn.id] = .init(id:thread, title:current.title, cwd:current.cwd, status:.awaitingReview,
                                   work:CodexWorkDetail(kind:.completed,text:"任务已完成，等待查看"),
                                   turnStartedAt:turn.startedAt ?? saved[turn.id]?.turnStartedAt,
                                   turnCompletedAt:end, updatedAt:end ?? turn.startedAt, completionTurnID:turn.id)
        }
        runningTurns[thread] = running.isEmpty ? nil : running
        successes[thread] = saved.isEmpty ? nil : saved
    }

    private func remove(conversationID: String) {
        successes[conversationID] = nil
        runningTurns[conversationID] = nil
        states.removeValue(forKey: conversationID)
        revisions.removeValue(forKey: conversationID)
        pendingUnreadStates.removeValue(forKey: conversationID)
        observedTimings.removeValue(forKey: conversationID)
    }

    nonisolated private static func precedes(
        _ lhs: CodexThreadActivity,
        _ rhs: CodexThreadActivity
    ) -> Bool {
        if lhs.status.orderingPriority != rhs.status.orderingPriority {
            return lhs.status.orderingPriority > rhs.status.orderingPriority
        }

        let lhsStartedAt = lhs.turnStartedAt ?? .distantPast
        let rhsStartedAt = rhs.turnStartedAt ?? .distantPast
        if lhsStartedAt != rhsStartedAt {
            return lhsStartedAt > rhsStartedAt
        }

        let lhsUpdatedAt = lhs.updatedAt ?? .distantPast
        let rhsUpdatedAt = rhs.updatedAt ?? .distantPast
        if lhsUpdatedAt != rhsUpdatedAt {
            return lhsUpdatedAt > rhsUpdatedAt
        }

        if lhs.id != rhs.id { return lhs.id < rhs.id }
        return (lhs.completionTurnID ?? "") < (rhs.completionTurnID ?? "")
    }
}
