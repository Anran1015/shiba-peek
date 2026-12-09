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
        let menu = panel.makePetMenu()
        let sourceItem = try #require(menu.items.first)
        #expect(sourceItem.submenu == nil)
        let source = try #require(sourceItem.view as? PetTaskSourceControl)
        let picker = source.control
        #expect((0..<picker.segmentCount).map { picker.label(forSegment: $0) } == ["关闭", "Codex", "GitHub Copilot"])
        picker.selectedSegment = try #require(TaskSource.allCases.firstIndex(of: .copilot))
        #expect(picker.sendAction(picker.action, to: picker.target))
        #expect(pet.threads.isEmpty && pet.taskSource == .copilot)
        #expect(PetModel(preferences: prefs).taskSource == .copilot)
        let rebuilt = try #require(panel.makePetMenu().items.first?.view as? PetTaskSourceControl)
        #expect(rebuilt.control.label(forSegment: rebuilt.control.selectedSegment) == "GitHub Copilot")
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
