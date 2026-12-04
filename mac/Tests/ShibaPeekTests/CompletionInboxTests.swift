import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct CompletionInboxTests {
    private func done(_ id: String, _ turn: String, _ seconds: Double) -> CodexThreadActivity {
        let finished = Date(timeIntervalSince1970: seconds)
        return .init(id: id, title: "Result " + id, cwd: nil, status: .awaitingReview, work: nil,
                     turnStartedAt: finished.addingTimeInterval(-1), turnCompletedAt: finished,
                     updatedAt: finished, completionTurnID: turn)
    }

    @Test func openingAcknowledgesTheBadgeButKeepsItsRowsUntilClosing() throws {
        let suite = "shiba-done-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let first = done("a", "one", 100)
        let busy = TestFixtures.activity(id: "b", status: .running, startedAt: 98)
        let pet = PetModel(preferences: preferences, taskStatusEnabled: true)
        pet.connected = true; pet.receiveTaskSnapshot([busy,first]); pet.receiveTaskSnapshot([busy])
        #expect(pet.taskBadge.menuSuffix == " ✓" && pet.runningCount == 1)
        pet.receiveTaskSnapshot([]); pet.connected = false
        #expect(pet.mood == .complete)
        let restored = PetModel(preferences: preferences, taskStatusEnabled: true)
        restored.connected = true; restored.receiveTaskSnapshot([busy,first]); restored.openTasks()
        #expect(restored.mood == .working && restored.displayThreads == [first,busy])
        restored.receiveTaskSnapshot([busy]); #expect(restored.displayThreads == [first,busy])
        restored.closeTasks();restored.openTasks()
        #expect(restored.displayThreads == [busy])
        let again = PetModel(preferences: preferences, taskStatusEnabled: true)
        again.connected = true; again.receiveTaskSnapshot([first,busy]); #expect(again.mood == .working)
        again.receiveTaskSnapshot([busy,done("a","two",101)]); #expect(again.mood == .complete)
    }

    @Test func visibleCardUpdatesWithoutBlinkingTheCompletionBadgeOrClearingAttention() {
        let pet = PetModel(preferences:nil, taskStatusEnabled:true)
        let first = done("a","one",100), next = done("a","two",101)
        let input = TestFixtures.activity(id:"b", status:.awaitingApproval, startedAt:nil)
        pet.connected = true; pet.openTasks(); pet.receiveTaskSnapshot([first,input])
        #expect(pet.taskBadge.menuSuffix == " 1" && pet.displayThreads == [input,first])
        pet.receiveTaskSnapshot([next,input]); #expect(pet.displayThreads == [input,next])
        pet.receiveTaskSnapshot([next]); #expect(pet.mood == .idle && pet.displayThreads == [next])
        pet.closeTasks();pet.receiveTaskSnapshot([first,next]); #expect(pet.threads.isEmpty)
    }

    @Test func hiddenPanelCannotConsumeANewCompletion() {
        _ = NSApplication.shared
        let pet = PetModel(preferences:nil,taskStatusEnabled:true)
        let panel = PetWindow(model:pet)
        defer { panel.close() }
        let result=done("a","one",100)
        pet.connected=true;pet.openTasks();pet.receiveTaskSnapshot([result]);#expect(pet.mood == .complete)
        panel.orderFrontRegardless();#expect(pet.mood == .idle && pet.displayThreads == [result])
        panel.orderOut(nil);let next=done("a","two",101);pet.receiveTaskSnapshot([next]);#expect(pet.mood == .complete)
        panel.orderFrontRegardless();#expect(pet.mood == .idle && pet.displayThreads == [next])
    }

    @Test func reorderingTwoFinishesInOneSecondDoesNotReviveTheBadge() {
        let pet = PetModel(preferences:nil, taskStatusEnabled:true)
        let first = done("a","one",100), second = done("a","two",100)
        pet.connected = true; pet.receiveTaskSnapshot([first,second]); pet.openTasks();pet.closeTasks()
        pet.receiveTaskSnapshot([second,first]); #expect(pet.threads.isEmpty)
        pet.receiveTaskSnapshot([first,second,done("a","three",100)]); #expect(pet.mood == .complete)
    }
}
