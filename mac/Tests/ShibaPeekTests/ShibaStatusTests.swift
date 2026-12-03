import Foundation
import Testing
@testable import ShibaPeek

struct ShibaStatusTests {
    @Test(arguments: ["failed", "interrupted", "canceled", "cancelled"])
    func unsuccessfulUnreadTurnDoesNotBecomeGreenCheck(_ status: String) {
        let activity = CodexActivityParser.activity(conversationID: "test", state: [
            "hasUnreadTurn": true,
            "turnHistory": ["history": ["entitiesByKey": [
                "t1": ["status": "completed", "turnStartedAtMs": 1000],
                "t2": ["status": status, "turnStartedAtMs": 2000]
            ]]]
        ])
        #expect(activity.status == .needsReview)
        #expect(activity.status.requiresAttention)
    }
    @MainActor @Test func pendingInputWinsOverCompletedChats() {
        let model = PetModel()
        model.connected = true
        model.threads = [
            TestFixtures.activity(id: "done", status: .awaitingReview, startedAt: nil),
            TestFixtures.activity(id: "input", status: .awaitingFeedback, startedAt: nil)
        ]
        #expect(model.mood == .attention)
        #expect(model.badgeNumber == 1)
        model.threads.removeLast()
        #expect(model.mood == .complete)
        model.connected = false
        #expect(model.mood == .disconnected)
    }
}
