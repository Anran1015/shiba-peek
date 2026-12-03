import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct ScreenRimTests {
    @Test(arguments: [false, true], [CGFloat(1.25), 1.5, 2.5])
    func circuitsStayInsideTheVisibleScreenInBothDirections(_ initialRight: Bool, _ scale: CGFloat) {
        let safe = CGRect(x:-1220,y:55,width:1140,height:755)
        let area = CGRect(x:safe.minX+2,y:safe.minY+2,width:safe.width-4,height:safe.height-4)
        let size = CGSize(width:ScreenRimRoute.walkingSize.width*scale,height:ScreenRimRoute.walkingSize.height*scale)
        let limits = CGRect(x:area.minX,y:area.minY,width:area.width-size.width,height:area.height-size.height)
        var rect = CGRect(x:initialRight ? limits.minX : limits.maxX,y:area.minY,width:size.width,height:size.height)
        var route = ScreenRimRoute(), walk = DesktopWalk(facingRight:initialRight)
        var walls = [Bool](), upwards = [Bool](), contained = true, smooth = true
        var verticalFrames = Set<Int>(), horizontalRows = Set<Int>(), stationTicks = 0
        for _ in 0..<9000 {
            let before = rect, wasHorizontal = route.section == .horizontal
            if wasHorizontal {
                horizontalRows.insert(Int(rect.minY.rounded()))
                let next = walk.advance(from:rect.origin,in:limits,scale:scale,elapsed:0.065)
                rect.origin = next
                if walk.reachedEdge {
                    walls.append(walk.facingRight); upwards.append(!route.onTop)
                    let started = route.start(at: next.y, right: walk.facingRight, area: area, scale: scale)
                    #expect(started)
                }
            } else {
                let sample = route.advance(area:area,scale:scale,elapsed:0.065)
                rect=sample.rect
                if let i=sample.wallFrame { verticalFrames.insert(i) }
                if route.section == .horizontal {
                    walk.face(right:sample.mirrored)
                    #expect(sample.inverted == route.onTop)
                    if route.onTop { #expect(abs(rect.maxY-area.maxY) < 0.001) }
                }
            }
            let bubbleY = rect.maxY+33 > safe.maxY ? rect.minY-32 : rect.maxY+1
            contained = contained && area.insetBy(dx:-0.001,dy:-0.001).contains(rect) && bubbleY>=safe.minY && bubbleY+31<=safe.maxY
            smooth = smooth && abs(rect.midX-before.midX) < 20*scale && abs(rect.midY-before.midY) < 25*scale
            if wasHorizontal && rect == before { stationTicks += 1 }
            if walls.count>=2 && route.section == .horizontal && !route.onTop { break }
        }
        #expect(walls == [initialRight,!initialRight] && upwards == [true,false])
        #expect(contained && smooth && stationTicks==0 && horizontalRows.count == 2)
        #expect(verticalFrames.count >= 20 && walk.facingRight == initialRight)
        #expect(abs(rect.minY-area.minY)<0.001)
    }

    @Test func aBoundaryTooSmallForTheWallPoseIsADeadEnd() {
        var route = ScreenRimRoute()
        let started = route.start(at: 10, right: true, area: CGRect(x: 0, y: 0, width: 150, height: 170), scale: 2.5)
        #expect(!started)
        #expect(route.section == .horizontal)
    }

    @Test(arguments: [false, true])
    func ceilingFeetAndTransparentPixelsHaveMatchingRightClickTargets(_ right: Bool) throws {
        _ = NSApplication.shared
        let model = PetModel(preferences: nil)
        let window = PetWindow(model: model)
        defer { window.close() }
        model.toggleRoaming()
        model.desktopLocalOrigin = CGPoint(x: 150,y: 60)
        model.displayWalk(frame: 0,facingRight: right,inverted: true)
        let bitmap=model.roamingBitmap, rect=model.petRect
        var pair: (Int,Int)?
        for y in stride(from:bitmap.pixelsHigh-1,through:bitmap.pixelsHigh*2/3,by:-3) {
            for x in stride(from:1,to:bitmap.pixelsWide,by:4) {
                let a=bitmap.colorAt(x:x,y:y)?.alphaComponent ?? 0
                let b=bitmap.colorAt(x:x,y:bitmap.pixelsHigh-1-y)?.alphaComponent ?? 0
                if a>0.95 && b<0.05 { pair=(x,y); break }
            }
            if pair != nil { break }
        }
        let (x,y) = try #require(pair)
        let u=(CGFloat(x)+0.5)/CGFloat(bitmap.pixelsWide), v=(CGFloat(y)+0.5)/CGFloat(bitmap.pixelsHigh)
        let worldX=rect.minX+(right ? 1-u : u)*rect.width
        func event(_ relativeY: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with:.rightMouseDown,location:CGPoint(x:worldX,y:rect.minY+relativeY*rect.height),
                                            modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,
                                            eventNumber:1,clickCount:1,pressure:1))
        }
        #expect(window.requestsPetMenu(try event(v)))
        #expect(!window.requestsPetMenu(try event(1-v)))
    }

    @Test func transitionImagesUseThePublishedHitCanvasForEveryCoat() {
        let model = PetModel(preferences:nil)
        model.toggleRoaming()
        for coat in PetCoat.allCases {
            model.selectCoat(coat)
            var samples: [[CGFloat]] = []
            for i in [0, 4, 8] {
                let blend = RimBlend(wallRight: true, walkRight: false, ceiling: true, walkOffsetPixels: 0, step: i)
                model.displayWalk(frame: nil, facingRight: false, blend: blend)
                let sprite = model.roamingBitmap
                #expect(abs(CGFloat(sprite.pixelsWide) * PetArtworkScale.walkPointPerPixel * model.scale - model.petRect.width) < 0.01)
                #expect(abs(CGFloat(sprite.pixelsHigh) * PetArtworkScale.walkPointPerPixel * model.scale - model.petRect.height) < 0.01)
                var alpha: [CGFloat] = []
                for y in stride(from: 2, to: sprite.pixelsHigh, by: 6) {
                    for x in stride(from: 2, to: sprite.pixelsWide, by: 6) {
                        alpha.append(sprite.colorAt(x: x, y: y)?.alphaComponent ?? 0)
                    }
                }
                samples.append(alpha)
            }
            // The inverted standing pose and vertical grip occupy different regions of the common canvas.
            // Compare their whole silhouettes and the midpoint rather than an arbitrary centre pixel.
            let walk = samples[0], midway = samples[1], grip = samples[2]
            #expect(walk.filter { $0 > 0.95 }.count > walk.count / 8)
            #expect(grip.filter { $0 > 0.95 }.count > grip.count / 8)
            let changes = walk.indices.filter { abs(walk[$0] - grip[$0]) > 0.9 }
            #expect(changes.count > walk.count / 20)
            let maxError = walk.indices.map { abs(midway[$0] - (walk[$0] + grip[$0]) / 2) }.max() ?? 1
            #expect(maxError < 0.02)
        }
    }
}
