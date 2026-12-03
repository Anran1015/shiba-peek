import Testing
@testable import ShibaPeek

struct CodexActivityProjectionOrderingTests {
    @Test func attentionSortsBeforeRunning() {
        let projection = projection(with: [
            ("running", .running, 300),
            ("feedback", .awaitingFeedback, 100),
            ("approval", .awaitingApproval, 200)
        ])

        #expect(projection.activities.map(\.id) == [
            "approval", "feedback", "running"
        ])
    }

    @Test func blockingThenUnreadThenRunning() {
        let projection = projection(with: [
            ("running", .running, 300),
            ("unread", .awaitingReview, nil),
            ("approval", .awaitingApproval, 100)
        ])

        #expect(projection.activities.map(\.id) == [
            "approval", "unread", "running"
        ])
    }

    @Test func sortsByTurnStartDescendingWithinGroup() {
        let projection = projection(with: [
            ("older", .running, 100),
            ("newer", .running, 200)
        ])

        #expect(projection.activities.map(\.id) == ["newer", "older"])
    }

    @Test func excludesIdleActivities() {
        let projection = projection(with: [
            ("idle", .idle, nil),
            ("running", .running, 100)
        ])

        #expect(projection.activities.map(\.id) == ["running"])
    }

    private func projection(
        with activities: [(String, CodexActivityStatus, Int?)]
    ) -> CodexActivityProjection {
        let projection = CodexActivityProjection()
        for (revision, activity) in activities.enumerated() {
            let (id, status, startedAt) = activity
            _ = projection.apply(
                method: "thread-stream-state-changed",
                params: [
                    "conversationId": id,
                    "change": [
                        "type": "snapshot",
                        "revision": revision + 1,
                        "conversationState": state(
                            id: id,
                            status: status,
                            startedAt: startedAt
                        )
                    ]
                ]
            )
        }
        return projection
    }

    private func state(
        id: String,
        status: CodexActivityStatus,
        startedAt: Int?
    ) -> [String: Any] {
        var state: [String: Any] = [
            "title": id,
            "threadRuntimeStatus": ["type": "idle"],
            "requests": [],
            "hasUnreadTurn": false
        ]

        if let startedAt {
            state["turnHistory"] = [
                "history": [
                    "entitiesByKey": [
                        "turn": [
                            "status": "inProgress",
                            "turnStartedAtMs": startedAt * 1_000,
                            "items": []
                        ]
                    ]
                ]
            ]
        }

        switch status {
        case .idle:
            break
        case .needsReview:
            state["requests"] = [["method": "item/tool/requestUserInput"]]
        case .running:
            state["threadRuntimeStatus"] = ["type": "active"]
        case .awaitingReview:
            state["hasUnreadTurn"] = true
        case .awaitingFeedback:
            state["requests"] = [[
                "method": "mcpServer/elicitation/request",
                "params": ["message": "Feedback"]
            ]]
        case .awaitingApproval:
            state["requests"] = [[
                "method": "item/commandExecution/requestApproval",
                "params": ["reason": "Approval"]
            ]]
        }
        return state
    }
}
