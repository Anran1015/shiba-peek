import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct HeadPatInteractionTests {
    private func event(_ type: NSEvent.EventType, at point: CGPoint, count: Int, in panel: PetWindow) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                       context: nil, eventNumber: 1, clickCount: count, pressure: 1))
    }

    private func click(_ point: CGPoint, count: Int, in panel: PetWindow) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            panel.sendEvent(try event(type, at: point, count: count, in: panel))
        }
    }

    private func face(_ pet: PetModel) -> CGPoint {
        let r = pet.petRect
        return CGPoint(x: r.minX + r.width * (pet.walkMirrored ? 0.79 : 0.21), y: r.minY + 0.55*r.height)
    }

    @Test(arguments: [PetModel.Edge.left, .right])
    func singleTapOpensTasksButDoubleTapPatsWithoutConsumingTheBadge(_ edge: PetModel.Edge) async throws {
        _ = NSApplication.shared
        let pet = PetModel(preferences: nil, taskStatusEnabled: true)
        pet.edge = edge; pet.stayOnDesktop(); pet.connected = true
        pet.receiveTaskSnapshot([TestFixtures.activity(id: "done", status: .awaitingReview, startedAt: 12)])
        let panel = PetWindow(model: pet)
        defer { panel.close() }
        panel.orderFrontRegardless()
        let head = face(pet)
        try click(head, count: 1, in: panel)
        try click(head, count: 2, in: panel)
        let start = try #require(pet.headPatStartedAt)
        // The glove fades in after the gesture begins. Sample it at contact.
        panel.updatePointer(at: head, time: start + 0.234)
        #expect(pet.showPatHand)
        panel.updatePointer(at: .zero, time: start + 0.25)
        #expect(!pet.showPatHand && pet.headPatStartedAt == start)
        #expect(!pet.showPanel && pet.mood == .complete)
        try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.08))
        #expect(!pet.showPanel && pet.mood == .complete)
        pet.cancelHeadPat()
        try click(head, count: 1, in: panel)
        try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.08))
        #expect(pet.showPanel && pet.mood == .idle && pet.headPatStartedAt == nil)
    }

    @Test func dragAndChangeOfModeCancelThePat() throws {
        let pet = PetModel(preferences: nil)
        pet.stayOnDesktop()
        let panel = PetWindow(model: pet)
        defer { panel.close() }
        panel.orderFrontRegardless()
        let head = face(pet)
        try click(head, count: 1, in: panel)
        panel.sendEvent(try event(.leftMouseDown, at: head, count: 2, in: panel))
        let moved = CGPoint(x: head.x + 12, y: head.y - 6)
        panel.sendEvent(try event(.leftMouseDragged, at: moved, count: 2, in: panel))
        #expect(pet.dragging)
        panel.sendEvent(try event(.leftMouseUp, at: head, count: 2, in: panel))
        #expect(!pet.dragging && pet.headPatStartedAt == nil)
        pet.startHeadPat(showHand: false)
        #expect(pet.headPatStartedAt != nil)
        pet.startNap()
        #expect(pet.headPatStartedAt == nil && pet.isNapping)
        pet.startHeadPat(showHand: true)
        #expect(pet.headPatStartedAt == nil)
    }

    @Test func reducedMotionFinishesAndRepeatedPatsRestartCleanly() async throws {
        let pet = PetModel(preferences: nil)
        pet.reduceMotion = true; pet.stayOnDesktop()
        pet.startHeadPat(showHand: true)
        let first = try #require(pet.headPatStartedAt)
        try await Task.sleep(for: .milliseconds(350))
        pet.startHeadPat(showHand: true)
        #expect((pet.headPatStartedAt ?? 0) > first)
        try await Task.sleep(for: .milliseconds(550))
        #expect(pet.headPatStartedAt != nil)
        try await Task.sleep(for: .milliseconds(350))
        #expect(pet.headPatStartedAt == nil && !pet.showPatHand)
    }
}
