import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ShibaPeek

@MainActor
struct GazeAndAttentionTests {
    @Test func extremeGlancesStayWithinTheEyeAperture() {
        #expect(PetGaze.center.pupilOffset == .center)
        #expect(PetGaze(x: 0.02, y: 0).pupilOffset.x > 0.0199)
        for angle in stride(from: 0.0, to: 2 * Double.pi, by: 0.1) {
            let target = PetGaze(x: cos(angle), y: sin(angle))
            let offset = target.pupilOffset
            #expect(abs(offset.x) < 0.45 && abs(offset.y) < 0.334)
            #expect(offset.x * target.x >= 0 && offset.y * target.y >= 0)
        }
        let icon = PetMenuIcon.image()
        #expect(icon.isTemplate && icon.size == NSSize(width: 18, height: 18))
        #expect(icon.tiffRepresentation != nil)
    }

    @Test(arguments: [PetModel.Edge.left, .right])
    func recliningPetTracksOutsideItsPanelAndResetsAtTheEdge(_ edge: PetModel.Edge) {
        _ = NSApplication.shared
        let model = PetModel(preferences: nil)
        model.reduceMotion = true
        model.edge = edge
        let panel = PetWindow(model: model)
        defer { panel.close() }
        let distant = CGPoint(x: model.size.width + 1400, y: model.size.height + 900)
        panel.updatePointer(at: distant)
        #expect(model.gaze == .center)
        model.stayOnDesktop()
        for percent in [PetModel.scaleRange.lowerBound, PetModel.defaultScale, PetModel.scaleRange.upperBound] {
            model.resize(to: percent)
            panel.updatePointer(at: distant)
            #expect(edge == .left ? model.gaze.x < -0.5 : model.gaze.x > 0.5)
            #expect(model.gaze.y < -0.2 && hypot(model.gaze.x,model.gaze.y) <= 1)
            #expect(panel.ignoresMouseEvents && !model.pointerOnFace)
        }
        model.dock()
        #expect(model.gaze == .center)
    }

    @Test(arguments: PetCoat.allCases)
    func gazeMovesBothPupilsUntilLidsClose(_ coat: PetCoat) throws {
        func image(_ x: CGFloat, _ phase: Int) throws -> Data {
            let art = ShibaArt(pose: .full, coat: coat, gaze: PetGaze(x:x,y:0))
            let renderer = ImageRenderer(content: art.artwork(eyelidPhase: phase).frame(width: 110,height: 63))
            renderer.scale = 3
            let cgImage = try #require(renderer.cgImage)
            return try #require(NSBitmapImageRep(cgImage: cgImage).representation(using: .png,properties: [:]))
        }
        for phase in [0,1,2,4,5] { #expect(try image(-1,phase) != image(1,phase)) }
        #expect(try image(-1,3) == image(1,3))
    }

    @Test func activeFlagsWinOverRunningAndUnreadWhenRequestListIsEmpty() {
        func status(_ flags:[String], _ activity:String = "active") -> CodexActivityStatus {
            CodexActivityParser.activity(conversationID:"t",state:["threadRuntimeStatus":["type":activity,"activeFlags":flags],"requests":[],"hasUnreadTurn":true]).status
        }
        #expect(status(["waitingOnUserInput"]) == .awaitingFeedback)
        #expect(status(["waitingOnUserInput","waitingOnApproval"]) == .awaitingApproval)
        #expect(status([]) == .running)
        #expect(status(["waitingOnApproval"],"idle") == .awaitingReview)
    }
}

