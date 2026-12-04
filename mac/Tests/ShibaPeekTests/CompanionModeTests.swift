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
        let wake = try #require(wakeMenu.item(withTitle: "趴下休息"))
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
        pet.startNap(at: 100)
        #expect(!pet.roaming && pet.ledgeFrame == nil && !pet.walkInverted)
        #expect(pet.napFrame > 0)
        for tick in 1...20 { pet.advanceNap(at: 100 + Double(tick) * 0.05) }
        #expect(pet.napFrame == 8)
    }

    @Test(arguments: [PetModel.Edge.left, .right], [false, true])
    func sleepingPetRendersStaggeredFades(_ edge: PetModel.Edge, _ reduced: Bool) async throws {
        let pet = PetModel(preferences: nil, taskStatusEnabled: true)
        pet.connected = true
        pet.threads = [TestFixtures.activity(id: "pending", status: .awaitingApproval, startedAt: nil)]
        pet.edge = edge
        pet.resize(to: PetModel.scaleRange.lowerBound)
        pet.reduceMotion = reduced
        pet.startNap(at: 100)
        var start = 100.0
        while pet.sleepMarksFrame == nil && start < 102 {
            start += 0.05
            pet.advanceNap(at: start)
        }
        #expect(pet.napFrame == 8 && pet.badgeNumber == 1)

        // Read actual alpha on transparent desktop pixels around a particular moving letter.
        func opacity(tick: Int, slot: Int) async throws -> CGFloat {
            await Task.yield()
            pet.advanceNap(at: start + (Double(tick) + 0.1) / 20)
            let rect = pet.petRect
            let renderer = ImageRenderer(content: PetScene(model: pet)
                .offset(x: -rect.minX, y: rect.maxY - pet.size.height)
                .frame(width: rect.width, height: rect.height, alignment: .topLeading).clipped())
            renderer.scale = 3
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            let phase = reduced ? [0.18, 0.50, 0.82][slot] : min(1, Double(tick - 18 * slot) / 52)
            var x = 148 + 48 * phase + 2.2 * sin(phase * .pi * 1.5)
            if edge == .left { x = 330 - x }
            let y = 68 - 49 * phase
            let sampleX = Int(rect.width * x / 330 * 3)
            let sampleY = Int(rect.height * y / 189 * 3)
            var peak: CGFloat = 0
            for px in (sampleX-4)...(sampleX+4) {
                for py in (sampleY-4)...(sampleY+4) {
                    peak = max(peak, bitmap.colorAt(x: px, y: py)?.alphaComponent ?? 0)
                }
            }
            return peak
        }
        #expect(try await opacity(tick: 28, slot: 0) > 0.9)
        let fading = try await opacity(tick: 40, slot: 0)
        #expect(fading > 0.35 && fading < 0.75)
        #expect(try await opacity(tick: 40, slot: 1) > 0.9)
        #expect(try await opacity(tick: 48, slot: 0) < 0.18)
        #expect(try await opacity(tick: 52, slot: 2) > 0.9)
        let frame = pet.sleepMarksFrame
        pet.advanceNap(at: start + 6.405)
        #expect(pet.sleepMarksFrame == frame)
        pet.touchPet(at: start + 7)
        pet.advanceNap(at: start + 7)
        #expect(pet.sleepMarksFrame == nil && pet.badgeNumber == 1)
    }

    @Test func eachModeSelectsDirectlyAndReselectingKeepsItActive() throws {
        let pet = PetModel(preferences: nil)
        let window = PetWindow(model: pet)
        defer { window.close() }
        func choose(_ mode: PetMode) throws {
            let menu = window.fetchGame?.makeMenu() ?? window.makePetMenu()
            let item = try #require(menu.item(withTitle: mode.rawValue))
            menu.performActionForItem(at: menu.index(of: item))
            let expected = PetMode.allCases.map(\.rawValue)
            let modes = menu.items.filter { expected.contains($0.title) }
            #expect(modes.map(\.title) == expected)
            #expect(modes.filter { $0.state == .on }.map(\.title) == [mode.rawValue])
            #expect(window.currentMode == mode)
        }
        let screen = try #require(window.screen ?? NSScreen.main)
        for side in [PetModel.Edge.left, .right] {
            try choose(.rest)
            let targetX = screen.frame.minX + screen.frame.width * (side == .left ? 0.25 : 0.75)
            window.setFrameOrigin(CGPoint(x: targetX - pet.petRect.midX, y: screen.visibleFrame.midY))
            try choose(.edge)
            let dockedFrame = window.frame
            #expect(pet.edge == side)
            try choose(.edge)
            #expect(window.frame == dockedFrame)
        }
        for origin in PetMode.allCases {
            for destination in PetMode.allCases {
                try choose(origin)
                let session = window.fetchGame
                try choose(origin)
                #expect(window.fetchGame === session)
                try choose(destination)
            }
        }
        try choose(.rest)
        pet.reduceMotion = true
        pet.touchPet(at: 100)
        pet.advanceNap(at: 280)
        #expect(window.currentMode == .nap)
        pet.tap()
        #expect(window.currentMode == .rest)
    }

    @Test func onlyAParkedDogNapsAndTouchWakesIt() {
        let pet = PetModel(preferences: nil)
        pet.stayOnDesktop(); pet.reduceMotion = true; pet.touchPet(at: 100)
        pet.advanceNap(at: 279.999); #expect(pet.napFrame == 0)
        pet.advanceNap(at: 280); #expect(pet.napFrame == 8)
        pet.tap(); pet.advanceNap(at: ProcessInfo.processInfo.systemUptime)
        #expect(pet.napFrame == 0 && !pet.showPanel)
        pet.startNap(at: 300); #expect(pet.napFrame == 8)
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
