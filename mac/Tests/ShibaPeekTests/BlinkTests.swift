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
        var frames = Set<Data>()
        for phase in 0...5 {
            let renderer = ImageRenderer(content: ShibaArt(pose: pose, coat: coat).artwork(eyelidPhase: phase)
                .frame(width: pose.size.width, height: pose.size.height))
            renderer.scale = 3
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            frames.insert(try #require(bitmap.representation(using: .png, properties: [:])))
        }
        #expect(frames.count == 6)
    }
}
