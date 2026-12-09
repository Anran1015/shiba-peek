import AppKit
import SwiftUI
import Testing
@testable import ShibaPeek

@MainActor
struct MiniHeadTests {
    @Test func openTaskCardRefreshesLanguageWithoutChangingChatTitles() async throws {
        let saved = AppLanguage.preference
        defer { AppLanguage.select(saved) }
        AppLanguage.select(.english)
        let model = PetModel(preferences: nil, taskStatusEnabled: true)
        model.connectionStatus = .resynchronizing
        model.reduceMotion = true
        model.threads = [TestFixtures.activity(id: "未命名任务", status: .running, startedAt: nil),
                         TestFixtures.activity(id: "", status: .running, startedAt: nil)]
        model.openTasks()
        let window = PetWindow(model: model)
        defer { window.close() }
        let host = try #require(window.contentView)
        func collapseButton(in view: NSView) -> CardActionButton? {
            if let button = view as? CardActionButton { return button }
            return view.subviews.lazy.compactMap { collapseButton(in: $0) }.first
        }
        func waitForLabel(_ label: String) async throws {
            for _ in 0..<30 {
                host.layoutSubtreeIfNeeded()
                if collapseButton(in: host)?.accessibilityLabel() == label { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(collapseButton(in: host)?.accessibilityLabel() == label)
        }
        try await waitForLabel("Collapse task card")
        #expect(model.connectionText == "Syncing again…")
        #expect(model.displayThreads.map(\.displayTitle) == ["未命名任务", "Untitled task"])
        AppLanguage.select(.chinese)
        try await waitForLabel("收起任务卡片")
        #expect(model.connectionText == "正在重新同步…" && model.showPanel)
        #expect(model.displayThreads.map(\.displayTitle) == ["未命名任务", "未命名任务"])
    }

    @Test(arguments: [PetModel.Edge.left, .right])
    func minusAcceptsFirstClickWhileBusyAndCanReopen(_ edge: PetModel.Edge) async throws {
        _ = NSApplication.shared
        let model = PetModel(preferences: nil, taskStatusEnabled: true)
        model.edge = edge
        model.reduceMotion = true
        model.connected = true
        model.threads = [TestFixtures.activity(id: "busy", status: .running, startedAt: nil)]
        model.openTasks()
        let window = PetWindow(model: model)
        defer { window.close() }
        let host = try #require(window.contentView)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()

        func button(in view: NSView) -> CardActionButton? {
            if let match = view as? CardActionButton, match.accessibilityLabel() == L10n.text("收起任务卡片", "Collapse task card") { return match }
            return view.subviews.lazy.compactMap { button(in: $0) }.first
        }
        let minus = try #require(button(in: host))
        #expect(!window.canBecomeKey)
        #expect(minus.acceptsFirstMouse(for: nil))
        #expect(minus.bounds.width >= 32 && minus.bounds.height >= 28)
        // The margin around the glyph must also reach the embedded native control.
        let point = minus.convert(CGPoint(x: 3, y: minus.bounds.midY), to: nil)
        window.updatePointer(at: point)
        #expect(!window.ignoresMouseEvents)
        // AppKit's hitTest takes a point in the receiver's superview coordinates.
        let parent = try #require(host.superview)
        let hit = try #require(host.hitTest(parent.convert(point, from: nil)))
        #expect(hit === minus || hit.isDescendant(of: minus), "Hit view: \(type(of: hit))")
        minus.performClick(nil)
        #expect(!model.showPanel && model.pose == .full)
        #expect(model.runningCount == 1)
        window.updatePointer(at: point)
        #expect(window.ignoresMouseEvents)
        model.tap()
        #expect(model.showPanel && model.pose == .full)
    }

    @Test(arguments: [PetModel.Edge.left, .right])
    func visibleHeadAcceptsPointerOnEitherEdgeAndRetracts(_ edge: PetModel.Edge) async throws {
        _ = NSApplication.shared
        let model = PetModel(preferences: nil, taskStatusEnabled: true)
        model.edge = edge
        model.connected = true
        let panel = PetWindow(model: model)
        defer { panel.close() }
        let bounds = CGRect(origin: .zero, size: model.size)
        #expect(abs(model.petRect.intersection(bounds).width - 24 * PetModel.defaultScale) < 0.01)
        let visibleFace = CGPoint(x: edge == .right ? bounds.maxX - 9 : 9, y: model.petRect.midY)
        panel.updatePointer(at: visibleFace)
        #expect(model.pose == .hover)
        #expect(!panel.ignoresMouseEvents)
        #expect(abs(model.petRect.intersection(bounds).width - 34.4 * PetModel.defaultScale) < 0.01)
        panel.updatePointer(at: CGPoint(x: bounds.midX, y: bounds.midY))
        #expect(panel.ignoresMouseEvents)
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.pose == .rest)
        model.tap()
        #expect(bounds.contains(model.petRect))
        #expect(model.presentation == .desktop)
        #expect(!model.showPanel)
        #expect(model.petRect.width > 1.65 * model.petRect.height)
        let emptyCardSpace = CGPoint(x: model.cardRect.midX, y: model.cardRect.midY)
        panel.updatePointer(at: emptyCardSpace)
        #expect(panel.ignoresMouseEvents)
        model.hover(false)
        try await Task.sleep(for: .milliseconds(350))
        #expect(model.pose == .full)
        model.tap()
        #expect(model.showPanel)
        #expect(!model.petRect.intersects(model.cardRect))
        panel.updatePointer(at: CGPoint(x: model.cardRect.midX, y: model.cardRect.midY))
        #expect(!panel.ignoresMouseEvents)
        model.threads = [TestFixtures.activity(id: "1", status: .awaitingApproval, startedAt: nil)]
        #expect(model.badgeNumber == 1)
        #expect(bounds.contains(model.badgeRect))
        #expect(model.badgeRect.minY >= model.petRect.maxY)
        model.tap()
        #expect(!model.showPanel)
        #expect(model.pose == .full)
        model.dock()
        #expect(model.pose == .rest)
        model.openTasks()
        #expect(model.showPanel)
        model.closeTasks()
        #expect(model.presentation == .desktop)
    }

    @Test func desktopDropAndRelaunchRetainThePetWithoutAnOpenCard() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let suite = "ShibaPeekTests-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let model = PetModel(preferences: prefs, taskStatusEnabled: true)
        let panel = PetWindow(model: model)
        defer { panel.close() }
        model.tap()
        let start = CGPoint(x: panel.frame.minX + model.petRect.midX,
                            y: panel.frame.minY + model.petRect.midY)
        let destination = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        panel.drag(to: destination, translation: CGSize(width: destination.x - start.x,
                                                       height: start.y - destination.y))
        panel.finishDrag(at: destination)
        let saved = try #require(model.savedDesktopPosition)
        #expect(abs(saved.x + model.petRect.width/2 - destination.x) < 1)
        #expect(abs(saved.y + model.petRect.height/2 - destination.y) < 1)
        model.openTasks()
        let newModel = PetModel(preferences: prefs, taskStatusEnabled: true)
        let restored = PetWindow(model: newModel)
        defer { restored.close() }
        #expect(newModel.presentation == .desktop)
        let visiblePet = newModel.petRect.offsetBy(dx: restored.frame.minX, dy: restored.frame.minY)
        #expect(abs(visiblePet.minX - saved.x) < 1 && abs(visiblePet.minY - saved.y) < 1)
        #expect(screen.visibleFrame.contains(visiblePet))
        newModel.openTasks()
        #expect(!newModel.cardRect.intersects(newModel.petRect))
        newModel.closeTasks()
        #expect(newModel.pose == .full)
        let edgePoint = CGPoint(x: screen.frame.minX + 4, y: destination.y)
        restored.drag(to: edgePoint, translation: CGSize(width: edgePoint.x - destination.x, height: 0))
        restored.finishDrag(at: edgePoint)
        #expect(newModel.presentation == .docked && newModel.edge == .left)
        #expect(PetModel(preferences: prefs).presentation == .docked)
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func taskCardHasOpaqueWhiteInterior(_ appearance: ColorScheme) throws {
        let model = PetModel(preferences: nil, taskStatusEnabled: true)
        model.connected = true
        model.attentionAvailable = true
        let renderer = ImageRenderer(content: SessionCard(model: model)
            .frame(width: 300, height: 330).environment(\.colorScheme, appearance))
        renderer.scale = 1
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        let color = try #require(bitmap.colorAt(x: 28, y: 120)?.usingColorSpace(.sRGB))
        #expect(color.alphaComponent > 0.995)
        #expect([color.redComponent, color.greenComponent, color.blueComponent].allSatisfy { $0 > 0.995 })
    }
}
