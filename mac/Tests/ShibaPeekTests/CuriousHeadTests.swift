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
