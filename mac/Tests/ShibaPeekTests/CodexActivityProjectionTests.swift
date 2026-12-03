import Foundation
import Testing
@testable import ShibaPeek

struct CodexActivityProjectionTests {
    @Test func snapshotCreatesVisibleActivity() {
        let projection = CodexActivityProjection()

        let result = projection.apply(
            method: "thread-stream-state-changed",
            params: snapshot(
                revision: 1,
                state: TestFixtures.runningState(items: [])
            )
        )

        guard case .updated = result else {
            Issue.record("Expected updated snapshot")
            return
        }
        #expect(projection.activities.map(\.id) == ["thread"])
    }

    @Test func unreadCompletedActivityRemainsUntilDesktopMarksItRead() {
        let projection = CodexActivityProjection()
        applySnapshot(
            to: projection,
            state: [
                "title": "Unread result",
                "threadRuntimeStatus": ["type": "idle"],
                "requests": [],
                "hasUnreadTurn": true
            ]
        )

        #expect(projection.activities.map(\.status) == [.awaitingReview])

        _ = projection.apply(
            method: "thread-stream-state-changed",
            params: [
                "conversationId": "thread",
                "change": [
                    "type": "patches",
                    "baseRevision": 1,
                    "revision": 2,
                    "patches": [[
                        "op": "replace",
                        "path": ["hasUnreadTurn"],
                        "value": false
                    ]]
                ]
            ]
        )

        #expect(projection.activities.isEmpty)
    }

    @Test func completionRetainsTimingObservedWhileRunning() throws {
        let completedAt = Date(timeIntervalSince1970: 5)
        let projection = CodexActivityProjection(now: { completedAt })
        applySnapshot(
            to: projection,
            revision: 1,
            state: TestFixtures.runningState(items: [])
        )

        applySnapshot(
            to: projection,
            revision: 2,
            state: [
                "title": "Completed task",
                "threadRuntimeStatus": ["type": "idle"],
                "requests": [],
                "hasUnreadTurn": false
            ]
        )
        _ = projection.apply(
            method: "thread-read-state-changed",
            params: [
                "conversationId": "thread",
                "hasUnreadTurn": true
            ]
        )

        let activity = try #require(projection.activities.first)
        #expect(activity.status == .awaitingReview)
        #expect(activity.turnStartedAt == Date(timeIntervalSince1970: 1))
        #expect(activity.turnCompletedAt == completedAt)
    }

    @Test func independentReadStateBroadcastsKeepEveryUnreadThread() {
        let projection = CodexActivityProjection()

        for (index, id) in ["one", "two", "three"].enumerated() {
            applySnapshot(
                to: projection,
                conversationID: id,
                state: [
                    "title": "Task \(index + 1)",
                    "threadRuntimeStatus": ["type": "idle"],
                    "requests": [],
                    "hasUnreadTurn": false,
                    "updatedAt": (index + 1) * 1_000
                ]
            )
            _ = projection.apply(
                method: "thread-read-state-changed",
                params: [
                    "conversationId": id,
                    "hasUnreadTurn": true
                ]
            )
        }

        #expect(Set(projection.activities.map(\.id)) == ["one", "two", "three"])
    }

    @Test func reconnectRetentionKeepsUnreadButDropsTransientWork() {
        let projection = CodexActivityProjection()
        applySnapshot(
            to: projection,
            conversationID: "unread",
            state: [
                "title": "Unread",
                "threadRuntimeStatus": ["type": "idle"],
                "requests": [],
                "hasUnreadTurn": true
            ]
        )
        applySnapshot(
            to: projection,
            conversationID: "running",
            state: TestFixtures.runningState(items: [])
        )

        projection.retainUnreadActivities()

        #expect(projection.activities.map(\.id) == ["unread"])
    }

    @Test func discontinuousPatchRequiresResync() {
        let projection = CodexActivityProjection()
        applySnapshot(
            to: projection,
            revision: 4,
            state: TestFixtures.runningState(items: [])
        )

        let result = projection.apply(
            method: "thread-stream-state-changed",
            params: [
                "conversationId": "thread",
                "change": [
                    "type": "patches",
                    "baseRevision": 3,
                    "revision": 5,
                    "patches": []
                ]
            ]
        )

        guard case .requiresResync = result else {
            Issue.record("Expected resynchronization")
            return
        }
    }

    private func applySnapshot(
        to projection: CodexActivityProjection,
        conversationID: String = "thread",
        revision: Int = 1,
        state: [String: Any]
    ) {
        _ = projection.apply(
            method: "thread-stream-state-changed",
            params: snapshot(
                conversationID: conversationID,
                revision: revision,
                state: state
            )
        )
    }

    private func snapshot(
        conversationID: String = "thread",
        revision: Int,
        state: [String: Any]
    ) -> [String: Any] {
        [
            "conversationId": conversationID,
            "change": [
                "type": "snapshot",
                "revision": revision,
                "conversationState": state
            ]
        ]
    }
}
