import AppKit
import SwiftUI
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

    @Test(arguments: [CodexActivityStatus.running, .awaitingApproval, .awaitingReview])
    func napMenuSleepsAndWakesWithoutClearingTaskBadges(_ status: CodexActivityStatus) throws {
        let pet = PetModel(preferences: nil, taskStatusEnabled: true)
        pet.connected = true
        pet.threads = [TestFixtures.activity(id: "task", status: status, startedAt: nil)]
        pet.reduceMotion = false
        let window = PetWindow(model: pet)
        defer { window.close() }
        let badge = pet.taskBadge
        let menu = window.makePetMenu()
        let nap = try #require(menu.item(withTitle: "打个盹"))
        menu.performActionForItem(at: menu.index(of: nap))
        #expect(pet.napFrame > 0 && pet.presentation == .desktop)
        let start = ProcessInfo.processInfo.systemUptime
        for tick in 1...20 { pet.advanceNap(at: start + Double(tick) * 0.05) }
        #expect(pet.napFrame == 8 && pet.taskBadge == badge)
        let wakeMenu = window.makePetMenu()
        let wake = try #require(wakeMenu.item(withTitle: "叫醒柴犬"))
        wakeMenu.performActionForItem(at: wakeMenu.index(of: wake))
        for tick in 21...30 { pet.advanceNap(at: start + Double(tick) * 0.05) }
        pet.advanceNap(at: start + 300)
        #expect(pet.napFrame == 0 && pet.taskBadge == badge)
    }

    @Test func napStartsOnSameTickAndSettlesARoamingDog() {
        let pet = PetModel(preferences: nil)
        pet.reduceMotion = false
        pet.toggleRoaming()
        pet.displayWalk(frame: nil, facingRight: true, ledge: 24, inverted: true)
        pet.advanceNap(at: 100)
        pet.toggleNap(at: 100)
        #expect(!pet.roaming && pet.ledgeFrame == nil && !pet.walkInverted)
        #expect(pet.napFrame > 0)
        for tick in 1...20 { pet.advanceNap(at: 100 + Double(tick) * 0.05) }
        #expect(pet.napFrame == 8)
    }

    @Test(arguments: [PetModel.Edge.left, .right], [false, true])
    func sleepingPetRendersThreeLetters(_ edge: PetModel.Edge, _ still: Bool) throws {
        let pet = PetModel(preferences: nil, taskStatusEnabled: true)
        pet.connected = true
        pet.threads = [TestFixtures.activity(id: "pending", status: .awaitingApproval, startedAt: nil)]
        pet.edge = edge
        pet.resize(to: PetModel.scaleRange.lowerBound)
        pet.reduceMotion = still
        pet.selectCoat(.black)
        pet.toggleNap(at: 100)
        for tick in 1...25 { pet.advanceNap(at: 100 + Double(tick) * 0.05) }
        #expect(pet.napFrame == 8 && pet.badgeNumber == 1)

        let renderer = ImageRenderer(content: PetScene(model: pet))
        renderer.scale = 3
        let scene = try #require(renderer.cgImage)
        let rect = pet.petRect
        let crop = CGRect(x: rect.minX * 3, y: (pet.size.height - rect.maxY) * 3,
                          width: rect.width * 3, height: rect.height * 3).integral
        let sprite = NSBitmapImageRep(cgImage: try #require(scene.cropping(to: crop)))
        for (x, y) in [(152, 66), (177, 43), (205, 20)] {
            let centerX = edge == .left ? 330 - x : x
            var ink = 0
            var outline = 0
            for px in (centerX - 11)...(centerX + 11) {
                for py in (y - 11)...(y + 11) {
                    let color = sprite.colorAt(x: px * sprite.pixelsWide / 330,
                                               y: py * sprite.pixelsHigh / 189)?.usingColorSpace(.sRGB)
                    guard let c = color, c.alphaComponent > 0.8 else { continue }
                    if max(c.redComponent, c.greenComponent, c.blueComponent) < 0.62 { ink += 1 }
                    if c.redComponent > 0.9 && c.greenComponent > 0.88 { outline += 1 }
                }
            }
            #expect(ink > 12 && outline > 8, "Missing sleep letter near (\(x), \(y)), ink=\(ink), outline=\(outline)")
        }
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
