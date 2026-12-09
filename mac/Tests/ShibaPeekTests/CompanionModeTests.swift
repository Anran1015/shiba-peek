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
        #expect(menu.item(withTitle: L10n.text("查看任务", "View tasks")) == nil)
        let modes = try menu.modeControl()
        #expect(modes.button(for: .fetch).title == PetMode.fetch.title && modes.button(for: .wander).title == PetMode.wander.title)
        let sources = try #require(menu.items.compactMap { $0.view as? PetTaskSourceControl }.first).control
        #expect(sources.label(forSegment: sources.selectedSegment) == TaskSource.off.title)
        sources.selectedSegment = try #require(TaskSource.allCases.firstIndex(of: .codex))
        sources.sendAction(sources.action, to: sources.target)
        #expect(PetModel(preferences: preferences).taskStatusEnabled)
        #expect(pet.mood == .disconnected && window.makePetMenu().item(withTitle: L10n.text("查看任务", "View tasks")) == nil)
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
        app.observeTaskStatus(for: pet, makeClient: {
            let transport = FakeDesktopIPCTransport()
            attempts.append(transport)
            return CodexDesktopIPCClient(socketPath: file.path, transport: transport, reconnectDelay: .milliseconds(5))
        })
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
        try menu.modeControl().button(for: .nap).performClick(nil)
        #expect(pet.napFrame > 0 && pet.presentation == .desktop)
        let start = ProcessInfo.processInfo.systemUptime
        for tick in 1...20 { pet.advanceNap(at: start + Double(tick) * 0.05) }
        #expect(pet.napFrame == 8 && pet.taskBadge == badge)
        let wakeMenu = window.makePetMenu()
        try wakeMenu.modeControl().button(for: .rest).performClick(nil)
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

    @Test func modeGridSupportsKeyboardSelectionInVisualOrder() throws {
        var choices: [PetMode] = []
        let grid = PetModeControl(selected: .rest) { choices.append($0) }
        let host = NSWindow(contentRect: grid.frame, styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        defer { host.close() }
        host.contentView = grid
        grid.layoutSubtreeIfNeeded()
        let wander = grid.button(for: .wander), nap = grid.button(for: .nap), rest = grid.button(for: .rest)
        #expect(nap.frame.minY == wander.frame.maxY + 4 && nap.frame.minX == wander.frame.minX)
        #expect(nap.frame.minX == rest.frame.maxX + 6 && nap.frame.minY == rest.frame.minY)
        #expect(rest.frame.height == 26 && rest.frame.width == nap.frame.width)
        #expect(grid.accessibilityRole() == .radioGroup)
        #expect(rest.accessibilityRole() == .radioButton && rest.state == .on)
        #expect(host.makeFirstResponder(wander))
        func press(_ text: String, keyCode: UInt16) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: host.windowNumber, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: false, keyCode: keyCode))
            host.firstResponder?.keyDown(with: event)
        }
        try press("\u{F701}", keyCode: 125) // Down arrow
        #expect(host.firstResponder === nap && choices.isEmpty)
        try press(" ", keyCode: 49)
        #expect(choices == [.nap] && nap.state == .on && rest.state == .off)
        #expect(nap.accessibilityValue() as? NSNumber == 1)
    }

    @Test func eachModeSelectsDirectlyAndReselectingKeepsItActive() throws {
        let pet = PetModel(preferences: nil)
        let window = PetWindow(model: pet)
        defer { window.close() }
        func choose(_ mode: PetMode) throws {
            let menu = window.fetchGame?.makeMenu() ?? window.makePetMenu()
            let grid = try menu.modeControl()
            grid.button(for: mode).performClick(nil)
            let modes = grid.subviews.compactMap { $0 as? NSButton }
            #expect(modes.map(\.title) == [PetMode.edge, .wander, .rest, .nap, .fetch, .solo].map(\.title))
            #expect(modes.filter { $0.state == .on }.map(\.title) == [mode.title])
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

    @Test func quietSpellsChooseOnceAndGiveSleepTheNextTurn() {
        var choices = 0
        var clock = SoloIdleClock { choices += 1; return 150 }
        func due(_ time: TimeInterval, eligible: Bool = true, sleeping: Bool = false) -> Bool {
            clock.advance(at: time, eligible: eligible, sleeping: sleeping)
        }
        #expect(!due(0))
        #expect(!due(149))
        #expect(!due(150, eligible: false))
        #expect(!due(300))
        #expect(!due(449))
        #expect(due(450))
        #expect(choices == 2)
        clock.restAfterPlay()
        #expect(!due(460))
        #expect(!due(610))
        #expect(!due(640)) // Docked: another quiet spell can follow.
        #expect(choices == 2)
        #expect(!due(641))
        #expect(choices == 3)
        #expect(!due(799, eligible: false, sleeping: true))
    }

    @Test func sleepTasksInteractionAndReducedMotionTakePriority() {
        let model = PetModel(preferences: nil, taskStatusEnabled: true)
        model.reduceMotion = false
        model.soloIdle = SoloIdleClock { 145 }
        let window = PetWindow(model: model)
        defer { window.close() }
        window.orderFrontRegardless()
        model.stayOnDesktop()
        model.touchPet(at: 0)
        window.advanceSoloIdle(at: 0)
        model.touchPet(at: 144)
        window.advanceSoloIdle(at: 145)
        #expect(window.fetchGame == nil)
        model.reduceMotion = true
        window.advanceSoloIdle(at: 300)
        #expect(window.fetchGame == nil)
        model.reduceMotion = false
        model.dragging = true
        #expect(!model.allowsAutomaticPlay)
        model.dragging = false
        model.connected = true
        for status in [CodexActivityStatus.running, .awaitingApproval, .awaitingReview] {
            model.threads = [TestFixtures.activity(id: "busy", status: status, startedAt: nil)]
            #expect(!model.allowsAutomaticPlay)
        }
        model.threads = []
        model.openTasks(); #expect(!model.allowsAutomaticPlay)
        model.closeTasks(); model.toggleRoaming(); #expect(!model.allowsAutomaticPlay)
        model.restFromRoaming()
        model.soloIdle = SoloIdleClock { nil }
        model.touchPet(at: 400)
        for t in [400.0, 545, 580, 900] {
            model.advanceNap(at: t)
            window.advanceSoloIdle(at: t)
        }
        #expect(window.currentMode == .nap && window.fetchGame == nil)
        model.startNap(at: 1000)
        model.soloIdle = SoloIdleClock { 145 }
        window.advanceSoloIdle(at: 1000); window.advanceSoloIdle(at: 1180)
        #expect(window.currentMode == .nap && window.fetchGame == nil)
    }
}
