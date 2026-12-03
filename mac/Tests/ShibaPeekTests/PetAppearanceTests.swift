import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct PetAppearanceTests {
    @Test func restoresSavedSizeWithinTheNewSliderRange() throws {
        let suite = "ShibaScale-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        for (saved, expected) in [(0.75, 1.25), (1.4, 1.4), (3.0, 2.5)] {
            prefs.set(saved, forKey: "petScale")
            let restored = PetModel(preferences: prefs)
            #expect(abs(Double(restored.scale) - expected) < 0.0001)
        }
    }

    @Test(arguments: [PetModel.Edge.left, .right], [PetCoat.white, .golden])
    func petMenuChangesCoatAndSizeInPlace(_ edge: PetModel.Edge, _ selected: PetCoat) throws {
        _ = NSApplication.shared
        let suite = "ShibaAppearance-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let model = PetModel(preferences: prefs)
        model.edge = edge
        model.connected = true
        let window = PetWindow(model: model)
        defer { window.close() }
        let bounds = CGRect(origin: .zero, size: model.size)
        func mouse(_ type: NSEvent.EventType, _ at: CGPoint, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: at, modifierFlags: flags, timestamp: 0,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                            clickCount: 1, pressure: 1))
        }
        let face = CGPoint(x: edge == .right ? bounds.maxX - 8 : 8, y: model.petRect.midY)
        #expect(window.requestsPetMenu(try mouse(.rightMouseDown, face)))
        #expect(window.requestsPetMenu(try mouse(.leftMouseDown, face, flags: .control)))
        #expect(!window.requestsPetMenu(try mouse(.leftMouseDown, face)))
        #expect(!window.requestsPetMenu(try mouse(.rightMouseDown, .zero)))

        let menu = window.makePetMenu()
        menu.update()
        let choice = try #require(menu.item(withTitle: selected.title))
        #expect(menu.item(withTitle: "黑柴")?.state == .on)
        menu.performActionForItem(at: menu.index(of: choice))
        #expect(model.coat == selected)
        #expect(window.makePetMenu().item(withTitle: selected.title)?.state == .on)
        let sizeItem = try #require(menu.items.first { $0.view is PetScaleControl })
        let slider = try #require((sizeItem.view as? PetScaleControl)?.slider)
        #expect(sizeItem.isEnabled && slider.isContinuous)
        #expect(slider.minValue == 125 && slider.maxValue == 250 && slider.doubleValue == 150)
        func adjust(_ value: Double) {
            slider.doubleValue = value
            #expect(slider.sendAction(slider.action, to: slider.target))
            #expect(abs(model.scale * 100 - value) < 0.001)
        }
        adjust(125)
        #expect(abs(model.petRect.intersection(bounds).width - 30) < 0.01)
        window.updatePointer(at: face)
        #expect(model.pose == .hover)
        adjust(250)
        #expect(abs(model.petRect.intersection(bounds).width - 86) < 0.01)

        model.tap()
        #expect(model.presentation == .desktop)
        model.openTasks()
        model.demonstrate(.complete)
        for value in [125.0, 150, 250, 175] {
            adjust(value)
            #expect(bounds.contains(model.petRect) && bounds.contains(model.badgeRect))
            #expect(!model.petRect.intersects(model.cardRect))
            #expect(model.badgeRect.width == 34 && model.badgeRect.minY >= model.petRect.maxY)
            let rect = model.petRect
            let faceX = edge == .right ? rect.minX + rect.width * 0.22 : rect.maxX - rect.width * 0.22
            #expect(window.requestsPetMenu(try mouse(.rightMouseDown, CGPoint(x: faceX, y: rect.midY))))
            #expect(!window.requestsPetMenu(try mouse(.rightMouseDown, CGPoint(x: model.cardRect.midX, y: model.cardRect.midY))))
        }
        let restored = PetModel(preferences: prefs)
        #expect(restored.coat == selected && restored.scale == 1.75 && restored.presentation == .desktop)
        let black = try #require(menu.item(withTitle: "黑柴"))
        menu.performActionForItem(at: menu.index(of: black))
        #expect(PetModel(preferences: prefs).coat == .black)
        #expect(model.presentation == .tasks && model.scale == 1.75)
    }
}
