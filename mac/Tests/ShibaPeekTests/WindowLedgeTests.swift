import AppKit
import CWander
import Testing
@testable import ShibaPeek

@MainActor
struct WindowLedgeTests {
    private let screen = CGRect(x: -300, y: 30, width: 1650, height: 980)
    private let window = LedgeWindow(id: 19, frame: CGRect(x: 220, y: 140, width: 520, height: 380))

    private var size: CGSize {
        let base = PetArtworkScale.walkingSize(width: 328, height: 314)
        return CGSize(width: base.width*1.5,height:base.height*1.5)
    }

    private func origins(left: Bool, y: CGFloat, inset: CGFloat = 0) -> (CGPoint, CGPoint) {
        let wall = left ? window.frame.minX : window.frame.maxX
        let at = wall - size.width * (left ? 0.74 : 0.26) + inset
        let dir: CGFloat = left ? 1 : -1
        return (CGPoint(x: at-dir, y: y), CGPoint(x: at+dir, y: y))
    }
    private func outcome(left: Bool, y: CGFloat, rows: [LedgeWindow]? = nil, inset: CGFloat = 0) -> WindowLedgeRoute.Encounter {
        let (a,b) = origins(left: left, y: y, inset: inset)
        return WindowLedgeRoute.encounter(stepFrom: a, to: b, size: size, screen: screen, scale: 1.5, windows: rows ?? [window])
    }
    private func contact(left: Bool, y: CGFloat, rows: [LedgeWindow]? = nil, inset: CGFloat = 0) -> WindowLedgeRoute? {
        if case .climb(let route) = outcome(left: left, y: y, rows: rows, inset: inset) { return route }
        return nil
    }
    private func isDeadEnd(_ encounter: WindowLedgeRoute.Encounter) -> Bool {
        if case .blocked = encounter { return true }; return false
    }

    @Test(arguments: [false, true])
    func onlyAnOutsideCrossingAtAnExposedWallAttaches(_ left: Bool) {
        #expect(contact(left: left, y: 176) != nil)
        #expect(contact(left: left, y: 15) == nil)
        #expect(contact(left: left, y: 580) == nil)
        #expect(contact(left: left, y: 176, inset: -10) == nil)
        #expect(contact(left: left, y: 176, inset: 10) == nil)
        let (a,b) = origins(left: left, y: 176)
        if case .clear = WindowLedgeRoute.encounter(stepFrom: b, to: a, size: size, screen: screen, scale: 1.5, windows: [window]) {} else { Issue.record("Already inside the window") }
        let cover = LedgeWindow(id: 99, frame: window.frame.insetBy(dx: -25, dy: -10), targetable: false)
        #expect(contact(left: left, y: 176, rows: [cover, window]) == nil)
        #expect(!isDeadEnd(outcome(left: left,y: 176,rows:[cover,window])))
        #expect(!isDeadEnd(outcome(left: left,y: 15)))
        #expect(!isDeadEnd(outcome(left: left,y: 580)))
        #expect(contact(left: left, y: 176, rows: [window, cover]) != nil)
        #expect(contact(left: left, y: 176, rows: [LedgeWindow(id: 50, frame: window.frame, targetable: false)]) == nil)
        let lowRoof = LedgeWindow(id: 77, frame: CGRect(x: window.frame.minX, y: 100, width: window.frame.width, height: 840))
        #expect(isDeadEnd(outcome(left:left,y:176,rows:[lowRoof])))
        let farX = left ? window.frame.maxX : window.frame.minX
        let farBlock = LedgeWindow(id: 91,frame: CGRect(x:farX-15,y:300,width:30,height:180),targetable:false)
        #expect(isDeadEnd(outcome(left:left,y:176,rows:[farBlock,window])))
        let roofBlock = LedgeWindow(id: 92,frame: CGRect(x:window.frame.midX-10,y:window.frame.maxY,width:20,height:30),targetable:false)
        #expect(isDeadEnd(outcome(left:left,y:176,rows:[roofBlock,window])))
    }

    @Test func samplingExcludesSelfAndOnlySelectsNormalAppWindows() {
        #expect(LedgeWindow.canTarget(owner: getpid(), layer: 0, alpha: 1, regular: true) == nil)
        #expect(LedgeWindow.canTarget(owner: getpid()+1, layer: 0, alpha: 1, regular: true) == true)
        #expect(LedgeWindow.canTarget(owner: getpid()+1, layer: 0, alpha: 1, regular: false) == false)
        #expect(LedgeWindow.canTarget(owner: getpid()+1, layer: 8, alpha: 1, regular: true) == false)
        #expect(LedgeWindow.canTarget(owner: getpid()+1, layer: 0, alpha: 0.01, regular: true) == nil)
    }

    @Test(arguments: [false, true], [CGFloat(145), 245, 435])
    func gripClimbRoofAndReleaseAtActualContactHeight(_ left: Bool, _ footY: CGFloat) throws {
        let scale: CGFloat = 1.5
        let wall = left ? window.frame.minX : window.frame.maxX
        let contactFoot = CGPoint(x: wall + (left ? -1 : 1)*size.width*0.24, y: footY)
        var route = try #require(contact(left: left, y: footY))
        var lastFoot = contactFoot
        let grip = route.advance(windows: [window], elapsed: 0, foot: lastFoot)
        let first = LedgeArt.rect(frame: try #require(grip.ledgeFrame), anchor: grip.position, mirrored: grip.mirrored, scale: scale)
        #expect(abs(first.midX-contactFoot.x) < 0.001 && abs(first.minY-contactFoot.y) < 0.001)
        var climbed = false, crossed = false, returned = false, anchored = true
        for _ in 0..<8000 {
            let sample = route.advance(windows: [window], elapsed: 1.0/30, foot: lastFoot)
            if let index = sample.ledgeFrame {
                let rect = LedgeArt.rect(frame: index, anchor: sample.position, mirrored: sample.mirrored, scale: scale)
                lastFoot = CGPoint(x: rect.midX, y: rect.minY)
                let farSide = route.state.phase == W_UNCREST || route.state.phase == W_DESCEND || route.state.phase == W_RELEASE
                anchored = anchored && sample.mirrored == (farSide ? !left : left)
                if route.state.phase == W_CREST { anchored = anchored && abs(sample.position.x - wall) < 0.001 }
                if index >= 105 || route.state.phase == W_CREST { climbed = true }
            } else {
                lastFoot = sample.position
                if route.state.phase == W_ROOF { crossed = crossed || abs(sample.position.x-wall) > 100 }
            }
            if sample.finished { returned = true; break }
        }
        #expect(anchored && crossed && climbed && returned)
        let farWall = left ? window.frame.maxX : window.frame.minX
        let farFoot = farWall + (left ? 1 : -1)*size.width*0.24
        #expect(abs(lastFoot.x-farFoot)<0.001 && abs(lastFoot.y-contactFoot.y)<0.001)
        #expect(route.state.facing == (left ? 1 : -1))
    }

    @Test func followsMovedCornerAndReleasesAtTheCurrentFeetIfItDisappears() throws {
        var route = try #require(contact(left: false, y: 200))
        let foot = CGPoint(x: window.frame.maxX+40, y: 200)
        for _ in 0..<5000 {
            _ = route.advance(windows: [window], elapsed: 0.033, foot: foot)
            if route.state.phase == W_CREST { break }
        }
        #expect(route.state.phase == W_CREST)
        let moved = LedgeWindow(id: window.id, frame: window.frame.offsetBy(dx: 65, dy: 17))
        let attached = route.advance(windows: [moved], elapsed: 0.033, foot: foot)
        #expect(attached.position == CGPoint(x: moved.frame.maxX, y: moved.frame.maxY))
        let visibleFoot = CGPoint(x: attached.position.x+30, y: attached.position.y-20)
        let released = route.advance(windows: [], elapsed: 0.033, foot: visibleFoot)
        #expect(route.state.phase == W_FINISHED && released.position == visibleFoot && !released.mirrored && released.finished)
        var horizontal = DesktopWalk(facingRight: released.mirrored)
        #expect(horizontal.advance(from: released.position, in: screen, scale: 1.5, elapsed: 0.05).y == visibleFoot.y)
    }

    @Test func nativeArtworkAndHitTestingUseTheSameRegisteredImage() throws {
        let model = PetModel(preferences: nil)
        model.toggleRoaming()
        for coat in PetCoat.allCases {
            model.selectCoat(coat)
            for i in [0, 23, 33, 50, 70, 83, 103, 105, 121, 128] {
                model.displayWalk(frame: nil, facingRight: false, ledge: i)
                let bitmap = model.roamingBitmap
                let crop = LedgeArt.bounds[i]
                #expect(bitmap.pixelsWide == Int(crop.width) && bitmap.pixelsHigh == Int(crop.height))
                let anchor = CGPoint(x: 550, y: 320)
                let right = LedgeArt.rect(frame: i, anchor: anchor, mirrored: false, scale: model.scale)
                let left = LedgeArt.rect(frame: i, anchor: anchor, mirrored: true, scale: model.scale)
                #expect(abs(left.midX + right.midX - 2 * anchor.x) < 0.001 && right.size == model.petRect.size)
            }
        }
    }
}
