import AppKit
import Combine
import SwiftUI
import Testing
@testable import ShibaPeek

@MainActor
struct BlinkTests {
    @Test(arguments: PetCoat.allCases, [PetModel.Edge.left, .right])
    func faceEntryPlaysOnceAtTheEdgeAndOnTheDesktop(_ coat: PetCoat, _ edge: PetModel.Edge) async throws {
        _ = NSApplication.shared
        let model = PetModel(preferences: nil, taskStatusEnabled: true)
        model.reduceMotion = false
        model.selectCoat(coat)
        model.edge = edge
        model.resize(to: edge == .right ? PetModel.scaleRange.upperBound : PetModel.scaleRange.lowerBound)
        model.demonstrate(.attention)
        let panel = PetWindow(model: model)
        defer { panel.close() }
        var entries = 0
        let observer = model.$blink.compactMap { $0 }.sink { _ in entries += 1 }
        defer { observer.cancel() }
        let edgeFace = CGPoint(x: edge == .right ? model.size.width - 6 : 6, y: model.petRect.midY)
        panel.updatePointer(at: edgeFace)
        #expect(model.pose == .hover && model.pointerOnFace)
        panel.updatePointer(at: edgeFace)
        try await Task.sleep(for: .milliseconds(300))
        panel.updatePointer(at: edgeFace)
        #expect(entries == 1)
        #expect((model.blink?.phase(at: ContinuousClock().now) ?? 0) == 0)
        panel.updatePointer(at: CGPoint(x: model.badgeRect.midX, y: model.badgeRect.midY))
        #expect(!model.pointerOnFace)
        model.openTasks()
        panel.updatePointer(at: CGPoint(x: model.cardRect.midX, y: model.cardRect.midY))
        #expect(!model.pointerOnFace)
        let rect = model.petRect
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * (edge == .left ? 1 - x : x), y: rect.minY + rect.height * y)
        }
        let body = point(0.57, 0.32)
        panel.updatePointer(at: body)
        #expect(!panel.ignoresMouseEvents && !model.pointerOnFace)
        let face = point(0.22, 0.58)
        panel.updatePointer(at: face)
        #expect(model.pointerOnFace)
        try await Task.sleep(for: .milliseconds(300))
        panel.updatePointer(at: face)
        #expect(entries == 2)
        panel.updatePointer(at: body)
        panel.updatePointer(at: face)
        try await Task.sleep(for: .milliseconds(300))
        #expect(entries == 3)
    }

    @Test func spontaneousBlinkUsesFreshDelaysAndNeverCatchesUpAfterASuspension() {
        var schedule=AwakeBlinkSchedule()
        var samples=[3.0,8.0,5.0,4.0].makeIterator()
        func tick(_ now:Double,_ enabled:Bool = true) -> Bool {
            schedule.shouldStart(at:now,eligible:enabled) { samples.next() ?? 4 }
        }
        #expect(!tick(0));#expect(!tick(1));#expect(!tick(2));#expect(tick(3))
        for i in 4..<12 { #expect(!tick(Double(i))) };#expect(tick(12))
        #expect(!tick(13));#expect(!tick(14,false));#expect(!tick(100))
        #expect(!tick(101));#expect(!tick(110));#expect(!tick(111))
    }

    @Test func randomRestAndWalkReuseHoverLidsAndSleepInterruptsImmediately() {
        let pet=PetModel(preferences:nil)
        pet.reduceMotion=false;pet.stayOnDesktop()
        func waitForBlink(at start:Int) {
            for i in 0..<3 { pet.advanceAwakeBlink(at:Double(start+i),visible:true,delay:{3});#expect(pet.blink==nil) }
            pet.advanceAwakeBlink(at:Double(start+3),visible:true,delay:{3});#expect(pet.blink != nil)
        }
        waitForBlink(at:0)
        let first=pet.blink?.start
        pet.updateFaceHover(true);#expect(pet.blink?.start==first)
        pet.startNap(at:3);#expect(pet.blink==nil)
        for i in 4...12 { pet.advanceAwakeBlink(at:Double(i),visible:true,delay:{3});#expect(pet.blink==nil) }
        pet.touchPet(at:13);pet.advanceNap(at:14)
        pet.toggleRoaming();waitForBlink(at:20)
        pet.advanceAwakeBlink(at:23,visible:false);#expect(pet.blink==nil)
        pet.reduceMotion=true
        for i in 30...40 { pet.advanceAwakeBlink(at:Double(i),visible:true,delay:{3});#expect(pet.blink==nil) }
    }

    @Test(arguments: PetCoat.allCases)
    func everyWalkingFrameHasFiveEyeOnlyPoses(_ coat:PetCoat) throws {
        for i in 0...24 {
            let gait=i==0 ? nil : i-1
            var unique=Set<Data>()
            for phase in 1...5 {
                let (patch,rect)=WalkBlinkOverlay.patch(coat:coat,frame:gait,phase:phase)
                #expect(CGRect(x:0,y:0,width:328,height:314).contains(rect))
                #expect(rect.minY>65 && rect.maxY<140 && rect.maxX<165)
                unique.insert(try #require(NSBitmapImageRep(cgImage:patch).representation(using:.png,properties:[:])))
            }
            #expect(unique.count==5)
        }
    }

    @Test func reducedMotionStopsAndSuppressesBlink() async throws {
        let model = PetModel(preferences: nil, taskStatusEnabled: true)
        model.reduceMotion = false
        model.updateFaceHover(true)
        #expect(model.blink != nil)
        model.reduceMotion = true
        #expect(model.blink == nil)
        model.updateFaceHover(false)
        model.updateFaceHover(true)
        try await Task.sleep(for: .milliseconds(250))
        #expect(model.blink == nil)
    }

    @Test func blinkSamplesTheApprovedTimingAndReturnsOpenOnLateFrames() {
        let start = ContinuousClock().now
        let blink = HoverBlink(start: start)
        let samples = [(0,0),(19,0),(20,1),(44,1),(45,2),(69,2),(70,3),(109,3),
                       (110,4),(149,4),(150,5),(189,5),(190,0),(750,0)]
        for (ms,phase) in samples {
            #expect(blink.phase(at: start.advanced(by: .milliseconds(ms))) == phase)
        }
    }

    @Test(arguments: PetCoat.allCases, HeadPose.allCases)
    func nativeArtworkDrawsDistinctClosingAndOpeningFrames(_ coat: PetCoat, _ pose: HeadPose) throws {
        let size = pose.size(for: coat)
        var frames = Set<Data>()
        for phase in 0...5 {
            let renderer = ImageRenderer(content: ShibaArt(pose: pose, coat: coat).artwork(eyelidPhase: phase)
                .frame(width: size.width, height: size.height))
            renderer.scale = 3
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            frames.insert(try #require(bitmap.representation(using: .png, properties: [:])))
        }
        #expect(frames.count == 6)
    }
}
