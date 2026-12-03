import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct CompanionModeTests {
    @Test func defaultAndPersistedModeUseTheSamePet() throws {
        let suite = "shiba-companion-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let pet = PetModel(preferences: preferences)
        #expect(!pet.taskStatusEnabled && pet.mood == .idle)
        pet.tap(); pet.tap(); pet.openTasks()
        #expect(pet.presentation == .desktop && !pet.showPanel)
        let window = PetWindow(model: pet)
        defer { window.close() }
        let menu = window.makePetMenu()
        #expect(menu.item(withTitle: "查看任务") == nil)
        #expect(menu.item(withTitle: "接球") != nil && menu.item(withTitle: "找自由") != nil)
        let toggle = try #require(menu.item(withTitle: "显示 Codex 任务状态"))
        #expect(toggle.state == .off)
        menu.performActionForItem(at: menu.index(of: toggle))
        #expect(PetModel(preferences: preferences).taskStatusEnabled)
        #expect(pet.mood == .disconnected && window.makePetMenu().item(withTitle: "查看任务") == nil)
        pet.connected = true
        pet.threads = [TestFixtures.activity(id: "waiting", status: .awaitingApproval, startedAt: nil)]
        pet.tap(); #expect(pet.showPanel && pet.mood == .attention)
        pet.setTaskStatusEnabled(false)
        #expect(pet.threads.isEmpty && !pet.showPanel && pet.mood == .idle)
        #expect(!PetModel(preferences: preferences).taskStatusEnabled)
    }

    @Test func monitoringIsConstructedOnlyOnOptInAndStopsRetrying() async throws {
        let pet = PetModel(preferences: nil)
        let app = PetAppDelegate()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var attempts: [FakeDesktopIPCTransport] = []
        app.observeTaskStatus(for: pet) {
            let transport = FakeDesktopIPCTransport()
            attempts.append(transport)
            return CodexDesktopIPCClient(socketPath: file.path, transport: transport, reconnectDelay: .milliseconds(5))
        }
        #expect(attempts.isEmpty)
        pet.setTaskStatusEnabled(true)
        let first = try #require(attempts.first)
        #expect(first.connectPaths == [file.path])
        first.emit(.failed("connection lost"))
        pet.setTaskStatusEnabled(false)
        try await Task.sleep(for: .milliseconds(40))
        #expect(first.connectPaths.count == 1 && !first.isActive && pet.mood == .idle)
        pet.setTaskStatusEnabled(true)
        #expect(attempts.count == 2 && attempts.last?.connectPaths == [file.path])
        pet.setTaskStatusEnabled(false)
    }

    @Test func onlyAParkedDogNapsAndTouchWakesIt() {
        let pet = PetModel(preferences: nil)
        pet.stayOnDesktop(); pet.reduceMotion = true; pet.touchPet(at: 100)
        pet.advanceNap(at: 279.999); #expect(pet.napFrame == 0)
        pet.advanceNap(at: 280); #expect(pet.napFrame == 8)
        pet.tap(); pet.advanceNap(at: ProcessInfo.processInfo.systemUptime)
        #expect(pet.napFrame == 0 && !pet.showPanel)
        pet.toggleNap(at: 300); #expect(pet.napFrame == 8)
        pet.toggleRoaming(); pet.advanceNap(at: 1000)
        #expect(pet.roaming && pet.napFrame == 0)
        for coat in PetCoat.allCases {
            for mirrored in [true,false] {
                let sprite = HeadArtwork.napSprite(coat: coat, frame: 8, mirrored: mirrored)
                #expect(sprite.pixelsWide == 330 && sprite.pixelsHigh == 189)
            }
        }
    }
}
