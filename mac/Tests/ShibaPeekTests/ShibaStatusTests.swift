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
    @MainActor @Test func oneBadgeSummarizesMixedChatsOnEverySurface() {
        let model = PetModel(preferences: nil, taskStatusEnabled: true)
        model.connected = true
        let finished = TestFixtures.activity(id: "done", status: .awaitingReview, startedAt: nil)
        let running = TestFixtures.activity(id: "busy", status: .running, startedAt: nil)
        let approval = TestFixtures.activity(id: "approve", status: .awaitingApproval, startedAt: nil)
        let input = TestFixtures.activity(id: "reply", status: .awaitingFeedback, startedAt: nil)
        for order in [[finished, running], [running, finished]] {
            model.threads = order
            #expect(model.mood == .working && model.taskBadge.menuSuffix == " ···")
            #expect(model.displayThreads.contains { $0.id == finished.id })
            model.threads += [approval, input]
            #expect(model.mood == .attention && model.taskBadge.menuSuffix == " 2")
        }
        model.threads = [finished]
        #expect(model.mood == .complete && model.taskBadge.menuSuffix == " ✓")
        model.threads = []
        #expect(model.mood == .idle && model.taskBadge.menuSuffix.isEmpty)
    }

    @MainActor @Test func pendingInputWinsOverCompletedChats() {
        let model = PetModel(preferences: nil, taskStatusEnabled: true)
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
