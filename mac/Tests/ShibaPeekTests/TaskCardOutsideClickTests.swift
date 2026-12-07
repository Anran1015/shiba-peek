import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct TaskCardOutsideClickTests {
    @Test func clickingAnotherWindowStillDeliversOneClickAndClosesOnlyTheCard() throws {
        let app = NSApplication.shared
        let model = PetModel(preferences:nil,taskStatusEnabled:true)
        let pet = PetWindow(model:model)
        let other = NSWindow(contentRect:CGRect(x:60,y:100,width:100,height:80),styleMask:.borderless,backing:.buffered,defer:false)
        other.isReleasedWhenClosed = false
        final class Receiver: NSView {
            var clicks = 0
            override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
            override func mouseDown(with event:NSEvent) { clicks += 1 }
        }
        let receiver = Receiver(frame:CGRect(x:0,y:0,width:100,height:80));other.contentView=receiver
        defer { other.close();pet.close() }
        pet.orderFrontRegardless(); model.openTasks(); other.orderFrontRegardless()
        let click=try #require(NSEvent.mouseEvent(with:.leftMouseDown,location:CGPoint(x:45,y:40),modifierFlags:[],timestamp:0,windowNumber:other.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1))
        app.sendEvent(click)
        #expect(receiver.clicks==1 && !model.showPanel && model.presentation == .desktop)
        model.openTasks();app.sendEvent(click)
        #expect(receiver.clicks==2 && !model.showPanel)
    }

    @Test(arguments: [PetModel.Edge.left, .right])
    func edgeHoverShowsOneCardWithoutUndockingAndRearmsOnLeave(_ edge: PetModel.Edge) {
        _ = NSApplication.shared
        let pet=PetModel(preferences:nil,taskStatusEnabled:true)
        pet.edge=edge;pet.connected=true
        let panel=PetWindow(model:pet)
        defer { panel.close() }
        panel.orderFrontRegardless()
        let origin=panel.frame.origin
        let face=CGPoint(x:edge == .left ? 9 : pet.size.width-9,y:pet.petRect.midY)
        panel.updatePointer(at:face,time:10);panel.updatePointer(at:face,time:10.34)
        #expect(!pet.showPanel && pet.isDocked)
        panel.updatePointer(at:face,time:10.36)
        #expect(pet.showPanel && pet.isDocked && pet.pose == .hover && panel.frame.origin == origin)
        #expect(!pet.cardRect.intersects(pet.petRect))
        let inside=CGPoint(x:pet.cardRect.midX,y:pet.cardRect.midY)
        panel.updatePointer(at:inside,time:10.4)
        #expect(pet.showPanel && !panel.ignoresMouseEvents)
        panel.updatePointer(at:face,time:11)
        panel.taskCardMouseDown(in:nil,at:.zero,type:.leftMouseDown)
        panel.updatePointer(at:face,time:12)
        #expect(!pet.showPanel && pet.isDocked && panel.frame.origin == origin)
        panel.updatePointer(at:.zero,time:12.1);panel.updatePointer(at:face,time:12.2);panel.updatePointer(at:face,time:12.6)
        #expect(pet.showPanel)
        pet.tap();#expect(pet.presentation == .desktop && !pet.showPanel)
        pet.dock(edge);pet.setTaskStatusEnabled(false)
        panel.updatePointer(at:face,time:13);panel.updatePointer(at:face,time:14)
        #expect(pet.isDocked && !pet.showPanel)
    }

    @Test func insideKeepsCardOpenAndBadgeUsesOnlyOneToggle() {
        let model=PetModel(preferences:nil,taskStatusEnabled:true)
        let panel=PetWindow(model:model)
        defer { panel.close() }
        panel.orderFrontRegardless();model.connected=true
        model.threads=[TestFixtures.activity(id:"work",status:.running,startedAt:nil)]
        model.openTasks()
        let card=CGPoint(x:model.cardRect.midX,y:model.cardRect.midY)
        panel.taskCardMouseDown(in:panel,at:card,type:.leftMouseDown)
        #expect(model.showPanel)
        panel.taskCardMouseDown(in:panel,at:CGPoint(x:model.badgeRect.midX,y:model.badgeRect.midY),type:.leftMouseDown)
        #expect(model.showPanel);model.toggleTaskCard();#expect(!model.showPanel)
        model.openTasks();panel.taskCardMouseDown(in:panel,at:.zero,type:.leftMouseDown);#expect(!model.showPanel)
    }
}
