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

    @Test func completionSurvivesReadCollapseReopenAndRestartUntilDismissed() throws {
        let suite = "shiba-done-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let pet = PetModel(preferences: preferences, taskStatusEnabled: true)
        let first = done("a", "one", 100)
        let busy = TestFixtures.activity(id: "b", status: .running, startedAt: 98)
        pet.connected = true
        pet.receiveTaskSnapshot([busy,first]); pet.openTasks(); pet.closeTasks()
        pet.receiveTaskSnapshot([busy]) // Codex has marked A read.
        #expect(pet.taskBadge.menuSuffix == " ✓" && pet.runningCount == 1)
        #expect(pet.displayThreads.map(\.id) == ["a", "b"])
        pet.receiveTaskSnapshot([]); pet.connected = false
        #expect(pet.mood == .complete && pet.displayThreads.count == 1)
        let restored = PetModel(preferences: preferences, taskStatusEnabled: true)
        restored.connected = true; restored.receiveTaskSnapshot([busy,first]); restored.openTasks()
        let attention = TestFixtures.activity(id: "c", status: .awaitingApproval, startedAt: nil)
        restored.receiveTaskSnapshot([attention,busy])
        #expect(restored.taskBadge.menuSuffix == " 1")
        restored.receiveTaskSnapshot([busy])
        #expect(restored.mood == .complete)
        restored.dismissCompletions([first])
        #expect(restored.mood == .working && restored.displayThreads == [busy])
        let again = PetModel(preferences: preferences, taskStatusEnabled: true)
        again.connected = true; again.receiveTaskSnapshot([first,busy]); #expect(again.mood == .working)
        again.receiveTaskSnapshot([busy,done("a","two",101)])
        #expect(again.mood == .complete)
    }

    @Test func dismissButtonClearsTheResultAndShowsTheStillRunningChat() async throws {
        _ = NSApplication.shared
        let pet = PetModel(preferences:nil, taskStatusEnabled:true)
        pet.connected = true
        pet.receiveTaskSnapshot([done("a","one",100), TestFixtures.activity(id:"b", status:.running, startedAt:99)])
        pet.openTasks()
        let window = PetWindow(model:pet)
        defer { window.close() }
        let host = try #require(window.contentView)
        host.layoutSubtreeIfNeeded();host.displayIfNeeded()
        try await Task.sleep(for:.milliseconds(100))
        host.layoutSubtreeIfNeeded()
        func clearButton(in view:NSView) -> CardActionButton? {
            if let b = view as? CardActionButton, b.accessibilityLabel() == "清除完成提醒" { return b }
            for subview in view.subviews { if let b = clearButton(in:subview) { return b } }
            return nil
        }
        let button = try #require(clearButton(in:host))
        #expect(button.acceptsFirstMouse(for:nil))
        button.performClick(nil)
        #expect(pet.showPanel && pet.mood == .working && pet.runningCount == 1)
    }

    @Test func reorderingTwoFinishesInOneSecondDoesNotReviveTheBadge() {
        let pet = PetModel(preferences:nil, taskStatusEnabled:true)
        let first = done("a","one",100), second = done("a","two",100)
        pet.connected = true; pet.receiveTaskSnapshot([first,second]); pet.dismissCompletions(pet.threads)
        pet.receiveTaskSnapshot([second,first]); #expect(pet.threads.isEmpty)
        pet.receiveTaskSnapshot([first,second,done("a","three",100)]); #expect(pet.mood == .complete)
    }

    @Test func staleDismissalCannotClearANewerTurnOrAnUnseenResult() {
        let pet = PetModel(preferences:nil, taskStatusEnabled:true)
        let old = done("a","one",100), next = done("a","two",101), other = done("b","one",98)
        let live = TestFixtures.activity(id:"a", status:.running, startedAt:102)
        pet.connected = true; pet.receiveTaskSnapshot([old]); let displayed = pet.threads
        pet.receiveTaskSnapshot([live,next,other,old]); pet.dismissCompletions(displayed)
        #expect(pet.displayThreads.map(\.taskRowID) == ["a:completed","b:completed","a:live"])
        pet.setTaskStatusEnabled(false); #expect(pet.threads.isEmpty)
        pet.setTaskStatusEnabled(true);pet.connected = true
        #expect(pet.mood == .complete)
        pet.dismissCompletions([next,other]); pet.receiveTaskSnapshot([other,old,next,live]); #expect(pet.threads == [live])
    }
}
