import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct TaskSourceTests {
    @Test func menuSwitchIsExclusiveAndReceiptsStayWithTheirSource() throws {
        let suite = "shiba-sources-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        prefs.set(true, forKey: "showCodexTaskStatus")
        let pet = PetModel(preferences: prefs)
        #expect(pet.taskSource == .codex)
        let id = UUID().uuidString
        let end = Date(timeIntervalSince1970: 12)
        let done = CodexThreadActivity(id: id, title: "Test task", cwd: nil, status: .awaitingReview,
                                       work: nil, turnStartedAt: end, turnCompletedAt: end, updatedAt: end, completionTurnID: "test-turn")
        pet.receiveTaskSnapshot([done])
        let panel = PetWindow(model: pet)
        defer { panel.close() }
        let choices = try #require(panel.makePetMenu().item(withTitle: "任务来源")?.submenu)
        let copilot = try #require(choices.item(withTitle: "GitHub Copilot"))
        choices.performActionForItem(at: choices.index(of: copilot))
        #expect(pet.threads.isEmpty && pet.taskSource == .copilot)
        #expect(PetModel(preferences: prefs).taskSource == .copilot)
        let checked = panel.makeTaskSetting().submenu?.items.filter { $0.state == .on }.map(\.title)
        #expect(checked == ["GitHub Copilot"])
        pet.receiveTaskSnapshot([done])
        panel.orderFrontRegardless(); pet.openTasks()
        #expect(pet.displayThreads == [done] && pet.threads.isEmpty)
        pet.selectTaskSource(.codex)
        #expect(!pet.showPanel && pet.threads == [done])
        pet.selectTaskSource(.copilot)
        pet.receiveTaskSnapshot([done])
        #expect(pet.threads.isEmpty)
        #expect(TaskSource.copilot.sessionURL(id)?.absoluteString.lowercased() == "ghapp://sessions/" + id.lowercased())
        #expect(TaskSource.codex.sessionURL(id)?.absoluteString == "codex://threads/" + id)
        #expect(TaskSource.copilot.sessionURL("../escape") == nil && TaskSource.off.sessionURL(id) == nil)
    }

    @Test func switchingOffDiscardsAnInFlightCopilotRead() async throws {
        let pet = PetModel(preferences: nil)
        let app = PetAppDelegate()
        var pending: CheckedContinuation<[CodexThreadActivity]?, Never>?
        var codexStarts = 0
        app.observeTaskStatus(for: pet, readCopilot: { _ in
            await withCheckedContinuation { pending = $0 }
        }, makeClient: {
            codexStarts += 1
            return CodexDesktopIPCClient(transport: FakeDesktopIPCTransport())
        })
        pet.selectTaskSource(.copilot)
        for _ in 0..<100 where pending == nil { try await Task.sleep(for: .milliseconds(5)) }
        let continuation = try #require(pending)
        pet.selectTaskSource(.off)
        continuation.resume(returning: [TestFixtures.activity(id: "old", status: .running, startedAt: 1)])
        try await Task.sleep(for: .milliseconds(20))
        #expect(!pet.connected && pet.threads.isEmpty && codexStarts == 0)
    }
}
