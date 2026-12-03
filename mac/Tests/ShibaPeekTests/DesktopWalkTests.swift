import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct DesktopWalkTests {
    @Test(arguments: [false, true], [CGFloat(88), 361])
    func flatRouteMovesContinuouslyAtTheSameHeight(_ right: Bool, _ y: CGFloat) {
        let allowed = CGRect(x: -600, y: 80, width: 1400, height: 360)
        var route = DesktopWalk(facingRight: right)
        var point = CGPoint(x: -25, y: y)
        var recordedFrames = Set<Int>(), monotone = true
        for _ in 0..<900 {
            let next = route.advance(from: point, in: allowed, scale: 1.5, elapsed: 1.0 / 30)
            monotone = monotone && next.y == y && (right ? next.x >= point.x : next.x <= point.x)
            if !route.reachedEdge { monotone = monotone && next.x != point.x }
            if let frame = route.frame { recordedFrames.insert(frame) }
            point = next
        }
        #expect(monotone && route.facingRight == right && route.reachedEdge && recordedFrames.count == 24)
    }

    @Test func allCoatsProvideStandingAndWalkingFramesWithASharedCanvas() {
        for coat in PetCoat.allCases {
            let stand = HeadArtwork.walkSprite(coat: coat, frame: nil)
            for i in 0..<24 {
                let sprite = HeadArtwork.walkSprite(coat: coat, frame: i)
                #expect(sprite.pixelsWide == stand.pixelsWide && sprite.pixelsHigh == stand.pixelsHigh)
                #expect(sprite.pixelsWide == 328 && sprite.pixelsHigh == 314)
            }
        }
    }

    @Test(arguments: [PetModel.Edge.left, .right])
    func roamingMenuAttentionAndUserPlacement(_ edge: PetModel.Edge) throws {
        _ = NSApplication.shared
        let suite = "DesktopWalk-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let model = PetModel(preferences: prefs, taskStatusEnabled: true)
        model.reduceMotion = false
        model.connected = true
        model.edge = edge
        let old = TestFixtures.activity(id: "old", status: .awaitingApproval, startedAt: nil)
        let new = TestFixtures.activity(id: "new", status: .awaitingFeedback, startedAt: nil)
        model.threads = [old]
        let window = PetWindow(model: model)
        defer { window.close() }
        window.visibleLedges = { _ in [] }
        let menu = window.makePetMenu()
        let item = try #require(menu.item(withTitle: "找自由"))
        #expect(item.state == .off)
        menu.performActionForItem(at: menu.index(of: item))
        #expect(model.roaming && model.presentation == .desktop)
        #expect(window.makePetMenu().item(withTitle: "找自由")?.state == .on)
        #expect(model.attentionCount == 1)
        #expect(PetModel(preferences: prefs).roaming)
        func position() -> CGPoint { model.petRect.offsetBy(dx: window.frame.minX, dy: window.frame.minY).origin }
        let start = position()
        let saved = model.savedDesktopPosition
        for _ in 0..<30 { window.advanceWalk(elapsed: 1.0 / 30) }
        #expect(position() != start && model.savedDesktopPosition == saved)
        model.threads = [old,new]
        let beforeAttention = position()
        let hover = model.petRect
        window.updatePointer(at: CGPoint(x: hover.midX, y: hover.midY))
        window.advanceWalk(elapsed: 0.05)
        #expect(position() != beforeAttention && model.attentionCount == 2)
        let paused = position()
        model.openTasks()
        model.threads = []
        window.advanceWalk(elapsed: 0.05)
        #expect(position() == paused && model.roaming && model.showPanel)
        model.closeTasks()
        model.reduceMotion = true
        window.advanceWalk(elapsed: 0.05)
        #expect(position() == paused)
        model.reduceMotion = false
        for _ in 0..<30 { window.advanceWalk(elapsed: 1.0 / 30) }
        #expect(position() != paused)
        model.dock(edge)
        #expect(!model.roaming && model.presentation == .docked && model.pose == .rest)
        #expect(!PetModel(preferences: prefs).roaming)
        model.toggleRoaming()
        model.toggleRoaming()
        #expect(model.presentation == .desktop && !model.roaming)
    }
    @Test(arguments: [0, 1, 2, 3])
    func restActionStopsWalkingAndClearsClimbing(_ mode: Int) throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let suite = "RestFromRoaming-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let model = PetModel(preferences: prefs, taskStatusEnabled: true)
        model.selectCoat(.white)
        let scale = model.scale
        let window = PetWindow(model: model)
        defer { window.close() }
        #expect(window.makePetMenu().item(withTitle: "趴下休息")?.state == .off)
        model.toggleRoaming()
        window.setFrameOrigin(CGPoint(x: screen.visibleFrame.maxX - window.frame.width,
                                      y: screen.visibleFrame.maxY - window.frame.height))
        switch mode {
        case 1: model.displayWalk(frame: nil, facingRight: true, ledge: 105)
        case 2: model.displayWalk(frame: nil, facingRight: true, blend: RimBlend(wallRight: true, walkRight: true, ceiling: false, walkOffsetPixels: 0, step: 4))
        case 3: model.displayWalk(frame: 5, facingRight: true, inverted: true)
        default: model.displayWalk(frame: 5, facingRight: true)
        }
        let menu = window.makePetMenu()
        let rest = try #require(menu.item(withTitle: "趴下休息"))
        menu.performActionForItem(at: menu.index(of: rest))
        #expect(!model.roaming && model.presentation == .desktop && model.pose == .full)
        #expect(model.walkFrame == nil && model.ledgeFrame == nil && model.rimBlend == nil && !model.walkInverted)
        #expect(!model.badgeBelow && model.napFrame == 0)
        #expect(model.coat == .white && model.scale == scale && model.taskStatusEnabled)
        #expect(!PetModel(preferences: prefs).roaming)
        #expect(window.makePetMenu().item(withTitle: "趴下休息")?.state == .on)
        let position = model.petRect.offsetBy(dx: window.frame.minX, dy: window.frame.minY)
        #expect(screen.visibleFrame.contains(position))
        if mode > 0 { #expect(abs(position.minY - screen.visibleFrame.minY - 2) < 0.01) }
        for _ in 0..<30 { window.advanceWalk(elapsed: 1.0 / 30) }
        #expect(model.petRect.offsetBy(dx: window.frame.minX, dy: window.frame.minY) == position)
        #expect(model.savedDesktopPosition == position.origin)
        model.restFromRoaming()
        #expect(model.petRect.offsetBy(dx: window.frame.minX, dy: window.frame.minY) == position)
        model.toggleRoaming()
        #expect(model.roaming && !model.walkInverted && model.ledgeFrame == nil && model.rimBlend == nil)
    }

}
