import AppKit
import SwiftUI
import Testing
@testable import ShibaPeek

@MainActor
struct CuriousHeadTests {
    @Test(arguments: PetCoat.allCases, [PetModel.Edge.left, .right])
    func entirePaintedPetCanTriggerIncludingTheFarPawAndTail(_ coat: PetCoat, _ side: PetModel.Edge) {
        let pet = PetModel(preferences:nil)
        pet.reduceMotion = false; pet.edge = side; pet.selectCoat(coat);pet.stayOnDesktop()
        let panel = PetWindow(model:pet)
        defer { panel.close() }
        let rect = pet.petRect
        func point(_ x:CGFloat, _ y:CGFloat) -> CGPoint {
            let u = side == .left ? 1-x/330 : x/330
            return CGPoint(x:rect.minX+u*rect.width,y:rect.maxY-y/189*rect.height)
        }
        for (x,y,shouldTilt) in [(65,80,true),(149,134,true),(38,160,true),(245,67,true),(295,20,false)] {
            pet.cancelCuriosity()
            for (dx,t) in [(0,0.0),(10,0.12),(0,0.24),(0,0.75)] { panel.updatePointer(at:point(CGFloat(x+dx),CGFloat(y)),time:t) }
            #expect(abs(pet.curiousTilt-(shouldTilt ? 14 : 0)) < 0.0001)
            #expect(side == .left ? pet.artworkTilt == -pet.curiousTilt : pet.artworkTilt == pet.curiousTilt)
        }
    }

    @Test func smallAndOvershootingStrokesUseTheRealPeak() {
        let paths = [[0,6,0], [0,9,16,8], [0,3,7,10,14,12,8]]
        for path in paths {
            var gesture=CuriousHeadTilt()
            for (i,x) in path.enumerated() { _=gesture.sample(CGPoint(x:150+x,y:124),at:Double(i)*0.03) }
            #expect(gesture.sample(CGPoint(x:150+path.last!,y:124),at:0.70)==14)
        }
        for path in [[0,3,0], [0,6,12,18]] {
            var gesture=CuriousHeadTilt()
            for (i,x) in path.enumerated() { _=gesture.sample(CGPoint(x:x,y:90),at:Double(i)*0.03) }
            #expect(gesture.sample(CGPoint(x:path.last!,y:90),at:0.70)==0)
        }
    }

    @Test func briefTransparentNotchPreservesTheStrokeButDoesNotCountAsTravel() {
        func afterGap(_ reentry:Int,_ delay:Double,_ returnDistance:Int) -> CGFloat {
            var gesture=CuriousHeadTilt()
            _=gesture.sample(CGPoint(x:100,y:63),at:0); _=gesture.sample(CGPoint(x:110,y:63),at:0.06)
            _=gesture.sample(nil,at:0.08,nearDog:true)
            _=gesture.sample(CGPoint(x:reentry,y:63),at:0.08+delay)
            let end=CGPoint(x:reentry-returnDistance,y:63)
            _=gesture.sample(end,at:0.12+delay);return gesture.sample(end,at:0.64+delay)
        }
        #expect(afterGap(103,0.04,0)==0)
        #expect(afterGap(103,0.04,6)==14)
        #expect(afterGap(103,0.16,6)==0)
        #expect(afterGap(65,0.04,6)==0)
    }

    @Test func rapidMouseEventsBetweenTicksReachThePetWithOrWithoutAnOpenTaskCard() throws {
        let pet=PetModel(preferences:nil,taskStatusEnabled:true);pet.reduceMotion=false;pet.stayOnDesktop()
        let panel=PetWindow(model:pet);defer { panel.close() };panel.orderFrontRegardless()
        for open in [false,true] {
            pet.cancelCuriosity();if open { pet.openTasks() }
            let rect=pet.petRect, start=ProcessInfo.processInfo.systemUptime
            func point(_ dx:CGFloat)->CGPoint { CGPoint(x:rect.minX+(150+dx)*rect.width/330,y:rect.maxY-124*rect.height/189) }
            panel.updatePointer(at:point(0),time:start)
            for (dx,t) in [(6.0,0.008),(0.0,0.018)] {
                let event=try #require(NSEvent.mouseEvent(with:.mouseMoved,location:point(dx),modifierFlags:[],timestamp:start+t,windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:0,pressure:0))
                panel.sendEvent(event)
            }
            panel.updatePointer(at:point(0),time:start+0.52);#expect(pet.curiousTilt==14)
        }
    }

    @Test func holdsForTwoSecondsAndStraightensIn350MillisecondsWithoutLooping() {
        var gesture=CuriousHeadTilt()
        let a=CGPoint(x:130,y:100), b=CGPoint(x:140,y:100)
        #expect(gesture.sample(a,at:0)==0);#expect(gesture.sample(b,at:0.1)==0)
        #expect(gesture.sample(a,at:0.2)==0)
        for i in 1...220 {
            let elapsed=Double(i)*0.04
            let tilt=gesture.sample(i.isMultiple(of:2) ? a : b,at:0.2+elapsed)
            if i==6 { #expect(abs(tilt-7)<0.001) }
            if (12...62).contains(i) { #expect(abs(tilt-14)<0.001) }
            if i==66 { #expect(abs(gesture.sample(a,at:0.2+2.655)-7)<0.001) }
            if i>=71 { #expect(tilt == 0) }
        }
        for i in 1...20 { _=gesture.sample(a,at:9+Double(i)*0.04) }
        _=gesture.sample(b,at:9.9);_=gesture.sample(a,at:10)
        #expect(gesture.sample(a,at:10.5)==14)
    }

    @Test func hoverOrSinglePassIsQuietAndSleepDragAndReducedMotionCancel() {
        let pet=PetModel(preferences:nil);pet.reduceMotion=false;pet.stayOnDesktop()
        for i in 0..<30 {pet.trackCuriosity(CGPoint(x:70+i*2,y:83),at:Double(i)*0.04);#expect(pet.curiousTilt==0)}
        func gesture(_ start:Double) {
            for (dx,t) in [(0,0.0),(12,0.1),(0,0.2),(0,0.7)] {pet.trackCuriosity(CGPoint(x:80+dx,y:92),at:start+t)}
        }
        gesture(5);#expect(pet.curiousTilt==14);pet.reduceMotion=true;#expect(pet.curiousTilt==0)
        gesture(6);#expect(pet.curiousTilt==0);pet.reduceMotion=false;gesture(8);#expect(pet.curiousTilt==14)
        pet.startNap(at:9);#expect(pet.curiousTilt==0);gesture(10);#expect(pet.curiousTilt==0)
        pet.touchPet(at:12);pet.advanceNap(at:13);pet.dragging=true;gesture(14);#expect(pet.curiousTilt==0)
        pet.dragging=false;pet.toggleRoaming();gesture(16);#expect(pet.curiousTilt==0)
    }
}
