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
            let control = PetScaleControl(model: restored)
            #expect(abs(control.slider.doubleValue - expected / 1.25 * 100) < 0.0001)
            #expect(prefs.double(forKey: "petScale") == saved)
        }
    }

    @Test func appearanceControlsCenterOnTheWholeMenu() throws {
        let model = PetModel(preferences: nil)
        let coat = PetCoatControl(model: model)
        let scale = PetScaleControl(model: model)
        let source = PetTaskSourceControl(model: model)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 310, height: 110),
                              styleMask: .borderless, backing: .buffered, defer: false)
        let host = try #require(window.contentView)
        for (index, row) in [source, coat, scale].enumerated() {
            host.addSubview(row)
            row.setFrameOrigin(NSPoint(x: 0, y: index * 32))
        }
        host.layoutSubtreeIfNeeded()
        func x(_ control: NSView) -> CGFloat { control.convert(control.bounds, to: host).minX }
        #expect(x(source.control) == x(coat.control) && x(coat.control) == x(scale.slider))
        #expect(coat.control.frame.size == source.control.frame.size)
        func segments(of control: NSSegmentedControl) throws -> [NSAccessibilityProtocol] {
            try #require(control.cell?.accessibilityChildren() as? [NSAccessibilityProtocol])
        }
        let sourceSegments = try segments(of: source.control), coatSegments = try segments(of: coat.control)
        #expect(sourceSegments.count == 3 && coatSegments.count == 3)
        let rects = sourceSegments.map { $0.accessibilityFrame() }
        for (frame, other) in zip(rects, coatSegments.map({ $0.accessibilityFrame() })) {
            #expect(frame.width > 0 && frame.height > 0)
            #expect(frame.minX == other.minX && frame.size == other.size)
            #expect(abs(frame.width - rects[0].width) <= 1)
        }
        #expect(sourceSegments.last?.accessibilityLabel() == "GitHub Copilot")
        #expect(sourceSegments.last?.accessibilityHelp() == "GitHub Copilot")
        let captions = [source, coat, scale].compactMap { $0.subviews.compactMap { $0 as? NSTextField }.first }
        #expect(captions.map(\.stringValue) == [L10n.text("任务来源", "Source"), L10n.text("毛色", "Coat"), L10n.text("大小", "Size")])
        #expect(captions.allSatisfy { $0.fittingSize.width <= $0.frame.width + 1 })
        let captionLeft = captions.map { $0.convert($0.bounds, to: host).minX }
        #expect(Set(captionLeft).count == 1 && x(source.control) > captionLeft[0])
        let choiceRight = coat.control.convert(coat.control.bounds, to: host).maxX
        #expect(abs(choiceRight - (host.bounds.maxX - menuColumn(in: coat).minX)) < 1)

    }

    @Test func languageMenuChangesNativeControlsAndCanRestoreSystemLanguage() throws {
        let saved = AppLanguage.preference
        defer { AppLanguage.select(saved) }
        let model = PetModel(preferences: nil)
        model.selectTaskSource(.copilot)
        model.selectCoat(.golden)
        let pet = PetWindow(model: model)
        defer { pet.close() }
        func choices(in menu: NSMenu) throws -> NSMenu {
            let item = try #require(menu.items.last)
            #expect(item.title == "Language / 语言")
            return try #require(item.submenu)
        }
        func choose(_ preference: LanguagePreference) throws -> NSMenu {
            let menu = pet.makePetMenu()
            let languages = try choices(in: menu)
            let choice = try #require(languages.items.first { $0.representedObject as? LanguagePreference == preference })
            languages.performActionForItem(at: languages.index(of: choice))
            let refreshed = pet.makePetMenu()
            let updated = try choices(in: refreshed)
            let selected = updated.items.filter { $0.state == .on }
            #expect(selected.count == 1 && selected.first?.representedObject as? LanguagePreference == preference)
            return refreshed
        }
        for (language, off, red, wander) in [(LanguagePreference.english, "Off", "Red", "Wandering"),
                                              (.chinese, "关闭", "赤柴", "找自由")] {
            let menu = try choose(language)
            let source = try #require(menu.items.first?.view as? PetTaskSourceControl)
            let coat = try #require(menu.items.compactMap { $0.view as? PetCoatControl }.first)
            #expect(source.control.label(forSegment: 0) == off && source.control.selectedSegment == 2)
            #expect(source.control.label(forSegment: 2) == "GHCP" && source.control.toolTip(forSegment: 2) == "GitHub Copilot")
            #expect(model.taskSource.title == "GitHub Copilot")
            #expect(coat.control.label(forSegment: coat.control.selectedSegment) == red)
            #expect(try menu.modeControl().button(for: .wander).title == wander)
        }
        _ = try choose(.system)
        #expect(model.coat == .golden && model.taskSource == .copilot)
    }

    @Test(arguments: [PetModel.Edge.left, .right], [PetCoat.white, .golden])
    func petMenuChangesCoatAndSizeInPlace(_ edge: PetModel.Edge, _ selected: PetCoat) throws {
        _ = NSApplication.shared
        let suite = "ShibaAppearance-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let model = PetModel(preferences: prefs, taskStatusEnabled: true)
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
        #expect(menu.items.first?.title == TaskSource.menuTitle)
        #expect(menu.items[1].view is PetCoatControl && menu.items[2].view is PetScaleControl)
        let coatView = try #require(menu.items.compactMap { $0.view as? PetCoatControl }.first)
        let switcher = try #require(coatView.subviews.compactMap { $0 as? NSSegmentedControl }.first)
        let coats = Array(PetCoat.allCases)
        #expect(switcher.segmentCount == 3 && switcher.selectedSegment == coats.firstIndex(of: .black))
        switcher.selectedSegment = try #require(coats.firstIndex(of: selected))
        #expect(switcher.sendAction(switcher.action, to: switcher.target))
        #expect(model.coat == selected)
        let rebuilt = try #require(window.makePetMenu().items.compactMap { $0.view as? PetCoatControl }.first)
        #expect(rebuilt.subviews.compactMap { $0 as? NSSegmentedControl }.first?.selectedSegment == coats.firstIndex(of: selected))
        let sizeItem = try #require(menu.items.first { $0.view is PetScaleControl })
        let slider = try #require((sizeItem.view as? PetScaleControl)?.slider)
        #expect(sizeItem.isEnabled && slider.isContinuous)
        #expect(slider.minValue == 100 && slider.maxValue == 200 && slider.doubleValue == 120)
        func adjust(_ value: Double) {
            slider.doubleValue = value
            #expect(slider.sendAction(slider.action, to: slider.target))
            #expect(abs(model.scale - value / 100 * 1.25) < 0.001)
            #expect(slider.accessibilityValueDescription() == "\(Int(value))%")
        }
        adjust(100)
        #expect(abs(model.petRect.intersection(bounds).width - 30) < 0.01)
        window.updatePointer(at: face)
        #expect(model.pose == .hover)
        adjust(200)
        #expect(abs(model.petRect.intersection(bounds).width - 86) < 0.01)

        model.tap()
        #expect(model.presentation == .desktop)
        model.openTasks()
        model.demonstrate(.complete)
        for value in [100.0, 120, 200, 140] {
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
        switcher.selectedSegment = try #require(coats.firstIndex(of: .black))
        #expect(switcher.sendAction(switcher.action, to: switcher.target))
        #expect(PetModel(preferences: prefs).coat == .black)
        #expect(model.presentation == .tasks && model.scale == 1.75)
    }
}
