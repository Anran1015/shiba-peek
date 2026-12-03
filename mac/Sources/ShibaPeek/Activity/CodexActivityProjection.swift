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
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    var activities: [CodexThreadActivity] {
        states
            .map(projectedActivity)
            .filter { $0.status != .idle }
            .sorted(by: Self.precedes)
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
        revisions = revisions.filter { retainedIDs.contains($0.key) }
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
                ? timing.completedAt
                : nil,
            updatedAt: activity.updatedAt
        )
    }

    private func updateTiming(for conversationID: String) {
        guard let state = states[conversationID] else { return }
        let activity = CodexActivityParser.activity(
            conversationID: conversationID,
            state: state
        )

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

    private func remove(conversationID: String) {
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

        return lhs.id < rhs.id
    }
}
