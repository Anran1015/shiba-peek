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
        let buttons = try #require(coat.accessibilityChildren() as? [NSButton])
        #expect(PetCoat.allCases.map(\.rawValue) == ["black", "golden", "sesame", "white"])
        #expect(buttons.map { $0.accessibilityLabel() } == PetCoat.allCases.map(\.title))
        #expect(coat.accessibilityRole() == .radioGroup)
        #expect(buttons.allSatisfy { $0.accessibilityRole() == .radioButton && $0.toolTip == $0.accessibilityLabel() })
        let first = try #require(buttons.first), last = try #require(buttons.last)
        #expect(x(source.control) == x(first) && x(first) == x(scale.slider))
        #expect(first.frame.width >= 24 && first.frame.height >= 24)
        for (left, right) in zip(buttons, buttons.dropFirst()) {
            #expect(left.frame.maxX == right.frame.minX && left.frame.size == right.frame.size)
        }
        let sourceSegments = try #require(source.control.cell?.accessibilityChildren() as? [NSAccessibilityProtocol])
        #expect(sourceSegments.count == 3)
        let rects = sourceSegments.map { $0.accessibilityFrame() }
        #expect(rects.allSatisfy { $0.height > 0 && $0.width > 0 && abs($0.width - rects[0].width) <= 1 })
        #expect(sourceSegments.last?.accessibilityLabel() == "GitHub Copilot")
        #expect(sourceSegments.last?.accessibilityHelp() == "GitHub Copilot")
        let captions = [source, coat, scale].compactMap { $0.subviews.compactMap { $0 as? NSTextField }.first }
        #expect(captions.map(\.stringValue) == [L10n.text("任务来源", "Source"), L10n.text("毛色", "Coat"), L10n.text("大小", "Size")])
        #expect(captions.allSatisfy { $0.fittingSize.width <= $0.frame.width + 1 })
        let captionLeft = captions.map { $0.convert($0.bounds, to: host).minX }
        #expect(Set(captionLeft).count == 1 && x(source.control) > captionLeft[0])
        let choiceRight = last.convert(last.bounds, to: host).maxX
        #expect(abs(choiceRight - (host.bounds.maxX - menuColumn(in: coat).minX)) < 1)
    }

    @Test func swatchesDrawTheCoatColorWithAGapAndRingAroundTheSelection() throws {
        _ = NSApplication.shared
        let model = PetModel(preferences: nil)
        let row = PetCoatControl(model: model)
        let window = NSWindow(contentRect: row.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = row
        row.layoutSubtreeIfNeeded()
        func render(_ button: NSButton) throws -> NSBitmapImageRep {
            let context = try #require(CGContext(data: nil, width: Int(button.bounds.width * 4),
                height: Int(button.bounds.height * 4), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.scaleBy(x: 4, y: 4)
            button.displayIgnoringOpacity(button.bounds, in: NSGraphicsContext(cgContext: context, flipped: false))
            return NSBitmapImageRep(cgImage: try #require(context.makeImage()))
        }
        for (coat, rgb) in [(PetCoat.black, 0x333333), (.golden, 0xF3B546), (.sesame, 0xA3907B), (.white, 0xFFFFFF)] {
            let button = try row.swatch(for: coat)
            let image = try render(button)
            var center = [Int](repeating: 0, count: 4)
            image.getPixel(&center, atX: image.pixelsWide / 2, y: image.pixelsHigh / 2)
            #expect(center == [rgb >> 16, (rgb >> 8) & 255, rgb & 255, 255])
        }
        let sesame = try row.swatch(for: .sesame)
        func alpha(_ image: NSBitmapImageRep, offset: CGFloat) throws -> CGFloat {
            let x = Int((sesame.bounds.midX + offset) * CGFloat(image.pixelsWide) / sesame.bounds.width)
            return try #require(image.colorAt(x: x, y: image.pixelsHigh / 2)).alphaComponent
        }
        #expect(try alpha(render(sesame), offset: 10.25) < 0.1)
        // The menu bar retains its row while the context menu can change the model.
        model.selectCoat(.sesame)
        row.refresh()
        let selected = try render(sesame)
        #expect(try alpha(selected, offset: 8.5) < 0.1)
        #expect(try alpha(selected, offset: 10.25) > 0.6)
        #expect(try row.swatch(for: .black).state == .off)
    }

    @Test func sizeSliderKnobSitsFlushAtBothEndsWithNoProtrudingFill() throws {
        _ = NSApplication.shared
        let model = PetModel(preferences: nil)
        let row = PetScaleControl(model: model)
        let window = NSWindow(contentRect: row.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = row
        row.layoutSubtreeIfNeeded()
        let slider = row.slider
        let cell = try #require(slider.cell as? NSSliderCell)
        let bar = cell.barRect(flipped: slider.isFlipped)

        slider.doubleValue = slider.minValue
        let leftKnob = cell.knobRect(flipped: slider.isFlipped)
        #expect(abs(leftKnob.minX - bar.minX) < 0.01 && abs(leftKnob.width - 14) < 0.01)

        slider.doubleValue = slider.maxValue
        let rightKnob = cell.knobRect(flipped: slider.isFlipped)
        #expect(abs(rightKnob.maxX - bar.maxX) < 0.01 && abs(rightKnob.width - 14) < 0.01)

        // Render both ends and verify the 14pt circle itself reaches the track edges (4pt above the 4pt bar).
        let scale = 4
        func pixel(at value: Double, x: CGFloat, y: CGFloat) throws -> [Int] {
            slider.doubleValue = value
            let context = try #require(CGContext(data: nil, width: Int(slider.bounds.width) * scale,
                height: Int(slider.bounds.height) * scale, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            slider.displayIgnoringOpacity(slider.bounds, in: NSGraphicsContext(cgContext: context, flipped: false))
            let image = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
            var rgba = [Int](repeating: 0, count: 4)
            image.getPixel(&rgba, atX: Int(x * CGFloat(scale)), y: Int(y * CGFloat(scale)))
            return rgba
        }
        let leftCircle = try pixel(at: slider.minValue, x: bar.minX + 2, y: bar.midY - 4)
        #expect(leftCircle[0] > 180 && leftCircle[1] > 130 && leftCircle[2] < 40 && leftCircle[3] == 255)
        let rightCircle = try pixel(at: slider.maxValue, x: bar.maxX - 2, y: bar.midY - 4)
        #expect(rightCircle[0] > 180 && rightCircle[1] > 130 && rightCircle[2] < 40 && rightCircle[3] == 255)
    }

    @Test func keyboardSelectsCoatsInSwatchOrder() throws {
        let model = PetModel(preferences: nil)
        let row = PetCoatControl(model: model)
        let window = NSWindow(contentRect: row.bounds, styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = row
        let red = try row.swatch(for: .golden), sesame = try row.swatch(for: .sesame)
        #expect(window.makeFirstResponder(red))
        func press(_ characters: String, keyCode: UInt16) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
            window.firstResponder?.keyDown(with: event)
        }
        try press(" ", keyCode: 49)
        #expect(model.coat == .golden)
        try press("\u{F703}", keyCode: 124)
        #expect(window.firstResponder === sesame && model.coat == .sesame && sesame.state == .on)
        try press("\u{F702}", keyCode: 123)
        #expect(window.firstResponder === red && model.coat == .golden && sesame.state == .off)
    }

    @Test func languageMenuChangesNativeControlsAndCanRestoreSystemLanguage() throws {
        let saved = AppLanguage.preference
        defer { AppLanguage.select(saved) }
        let model = PetModel(preferences: nil)
        model.selectTaskSource(.copilot)
        model.selectCoat(.sesame)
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
        for (language, off, names, wander) in [(LanguagePreference.english, "Off", ["Black", "Red", "Sesame", "White"], "Wandering"),
                                                (.chinese, "关闭", ["黑柴", "赤柴", "胡麻柴", "白柴"], "找自由")] {
            let menu = try choose(language)
            let source = try #require(menu.items.first?.view as? PetTaskSourceControl)
            let coat = try #require(menu.items.compactMap { $0.view as? PetCoatControl }.first)
            #expect(source.control.label(forSegment: 0) == off && source.control.selectedSegment == 2)
            #expect(source.control.label(forSegment: 2) == "GHCP" && source.control.toolTip(forSegment: 2) == "GitHub Copilot")
            #expect(model.taskSource.title == "GitHub Copilot")
            let buttons = try #require(coat.accessibilityChildren() as? [NSButton])
            #expect(buttons.map(\.toolTip) == names && buttons.map { $0.accessibilityLabel() } == names)
            #expect(buttons.filter { $0.state == .on }.map(\.title) == [names[2]])
            #expect(try menu.modeControl().button(for: .wander).title == wander)
        }
        _ = try choose(.system)
        #expect(model.coat == .sesame && model.taskSource == .copilot)
    }

    @Test(arguments: [PetModel.Edge.left, .right], [PetCoat.white, .golden, .sesame])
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
        #expect(menu.items[1].title == PetCoat.menuTitle)
        #expect(menu.items[1].view is PetCoatControl && menu.items[2].view is PetScaleControl)
        let coatView = try #require(menu.items.compactMap { $0.view as? PetCoatControl }.first)
        #expect(try coatView.swatch(for: .black).state == .on)
        let swatch = try coatView.swatch(for: selected)
        #expect(swatch.accessibilityPerformPress())
        #expect(model.coat == selected)
        #expect(prefs.string(forKey: "petCoat") == selected.rawValue)
        #expect(swatch.accessibilityValue() as? Int == 1)
        let rebuilt = try #require(window.makePetMenu().items.compactMap { $0.view as? PetCoatControl }.first)
        #expect(try rebuilt.swatch(for: selected).state == .on)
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
        try coatView.swatch(for: .black).performClick(nil)
        #expect(PetModel(preferences: prefs).coat == .black)
        #expect(model.presentation == .tasks && model.scale == 1.75)
    }
}
