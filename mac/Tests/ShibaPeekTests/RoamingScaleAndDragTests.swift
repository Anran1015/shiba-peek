import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct RoamingScaleAndDragTests {
    @Test(arguments: PetCoat.allCases, [CGFloat(1.25), 1.5, 2.5])
    func sameSavedHeadSizeInEachMode(_ coat: PetCoat, _ scale: CGFloat) throws {
        let suite = "RoamingScale-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName:suite))
        defer { prefs.removePersistentDomain(forName:suite) }
        let model = PetModel(preferences:prefs)
        model.selectCoat(coat); model.resize(to:scale)
        let reference = 44.8*scale
        #expect(abs(model.petRect.width-reference)<0.001)
        model.stayOnDesktop()
        let mask = HeadArtwork.image(coat.assetPrefix + "full-face-mask")
        var minX = mask.pixelsWide, maxX = -1
        // The middle row crosses the widest cheek section of every reclining mask.
        for x in 0..<mask.pixelsWide where (mask.colorAt(x:x,y:mask.pixelsHigh/2)?.alphaComponent ?? 0) > 0.5 {
            minX=min(minX,x); maxX=max(maxX,x)
        }
        let recliningHead = CGFloat(maxX-minX+1)/CGFloat(mask.pixelsWide)*model.petRect.width
        #expect(abs(recliningHead-reference) < 0.55*scale)
        model.toggleRoaming()
        for frame in [0,11,23] {
            model.displayWalk(frame:frame,facingRight:true)
            let sprite = model.roamingBitmap
            let head = model.petRect.width*172/CGFloat(sprite.pixelsWide)
            #expect(abs(head-reference)<0.001)
        }
        model.openTasks(); model.closeTasks()
        #expect(model.roaming && model.scale == scale)
        for frame in [0,50,104,105,128] {
            model.displayWalk(frame:nil,facingRight:false,ledge:frame)
            let unit = model.petRect.width/LedgeArt.bounds[frame].width
            #expect(abs(unit * (894.0/5*0.475)-reference) < 0.001)
        }
        model.toggleRoaming(); model.dock()
        let restored = PetModel(preferences:prefs)
        #expect(restored.coat == coat && restored.scale == scale && restored.petRect.width == reference)
    }

    @Test(arguments: [false,true], [false,true])
    func dragKeepsTheRoamingModeAndHeadingAtTheReleasePoint(_ climbing: Bool, _ nearEdge: Bool) throws {
        _ = NSApplication.shared
        let safe = try #require(NSScreen.main).visibleFrame
        let suite = "RoamingDrag-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName:suite))
        defer { prefs.removePersistentDomain(forName:suite) }
        prefs.set(true,forKey:"staysOnDesktop"); prefs.set("left",forKey:"edge"); prefs.set(1.25,forKey:"petScale")
        prefs.set(["x":safe.minX+safe.width*0.27,"y":safe.minY+30],forKey:"desktopPosition")
        let model = PetModel(preferences:prefs); model.reduceMotion = false
        let panel = PetWindow(model:model)
        defer { panel.close() }
        model.toggleRoaming()
        func rect() -> CGRect { model.petRect.offsetBy(dx:panel.frame.minX,dy:panel.frame.minY) }
        let first = rect()
        let wall = LedgeWindow(id:109,frame:CGRect(x:first.minX+0.74*first.width+2,y:safe.minY+5,width:160,height:250))
        panel.visibleLedges = { _ in climbing ? [wall] : [] }
        for _ in 0..<90 {
            panel.advanceWalk(elapsed:1.0/30)
            if !climbing || (model.ledgeFrame ?? 0)>=105 { break }
        }
        #expect(climbing == (model.ledgeFrame != nil))
        let oldFrame=model.ledgeFrame, heldRect=rect()
        let start=CGPoint(x:heldRect.midX,y:heldRect.midY)
        let drop=CGPoint(x:nearEdge ? safe.minX+4 : safe.midX,y:safe.midY)
        panel.drag(to:drop,translation:CGSize(width:drop.x-start.x,height:start.y-drop.y))
        let heldAtDrop=rect()
        panel.advanceWalk(elapsed:0.05)
        #expect(model.dragging && model.roaming && model.ledgeFrame == oldFrame && rect() == heldAtDrop)
        panel.visibleLedges = { _ in [] }
        panel.finishDrag(at:drop)
        #expect(!model.dragging && model.roaming && model.walkFacesRight && model.ledgeFrame == nil && model.presentation == .desktop)
        let released=rect()
        #expect(abs(released.midY-drop.y)<1)
        if nearEdge { #expect(abs(released.minX-safe.minX-2)<1) }
        else { #expect(abs(released.midX-drop.x)<1) }
        let restored=PetModel(preferences:prefs)
        #expect(restored.roaming && restored.walkFacesRight && restored.scale == 1.25)
        let saved = try #require(restored.savedDesktopPosition)
        #expect(hypot(saved.x-released.minX,saved.y-released.minY)<0.001)
        for _ in 0..<8 { panel.advanceWalk(elapsed:1.0/30) }
        #expect(rect().minX>released.minX && abs(rect().minY-released.minY)<0.001)
    }
}
