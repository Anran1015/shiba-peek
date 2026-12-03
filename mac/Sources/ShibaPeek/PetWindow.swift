import AppKit
import SwiftUI

/// Transparent all-Spaces panel with pixel hit-testing, adapted from
/// CalebLiu/diy-ai-desktop-pet (MIT). No Accessibility or Screen Recording access.
@MainActor
final class PetWindow: NSPanel {
    let model: PetModel
    private var tracking: Timer?
    private var screenObserver: NSObjectProtocol?
    private var grabOffset: CGPoint?
    private var lastActive = false
    private var showingPetMenu = false

    init(model: PetModel) {
        self.model = model
        super.init(contentRect: CGRect(origin: .zero, size: model.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        isReleasedWhenClosed = false; level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hidesOnDeactivate = false; ignoresMouseEvents = true
        let host = NSHostingView(rootView: PetScene(model: model))
        host.frame = CGRect(origin: .zero, size: model.size)
        contentView = host
        model.window = self
        restorePlacement()
        tracking = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackMouse() }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.restorePlacement() } }
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func orderOut(_ sender: Any?) {
        model.updateFaceHover(false)
        model.centerGaze()
        super.orderOut(sender)
    }

    override func sendEvent(_ event: NSEvent) {
        if requestsPetMenu(event), let host = contentView {
            showingPetMenu = true
            defer { showingPetMenu = false; trackMouse() }
            NSMenu.popUpContextMenu(makePetMenu(), with: event, for: host)
            return
        }
        super.sendEvent(event)
    }

    func requestsPetMenu(_ event: NSEvent) -> Bool {
        guard event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return false }
        let point = event.locationInWindow
        return hitsPet(at: point, pose: model.pose) || (model.pose == .hover && hitsPet(at: point, pose: .rest))
    }

    func showPetMenu() {
        guard let host = contentView else { return }
        let rect = model.petRect.intersection(host.bounds)
        let point = host.convert(CGPoint(x: rect.midX, y: rect.midY), from: nil)
        showingPetMenu = true
        defer { showingPetMenu = false; trackMouse() }
        makePetMenu().popUp(positioning: nil, at: point, in: host)
    }

    func makePetMenu() -> NSMenu {
        let menu = NSMenu()
        // The size row receives input through its slider rather than a menu item action.
        menu.autoenablesItems = false
        for coat in PetCoat.allCases {
            let item = menu.addItem(withTitle: coat.title, action: #selector(chooseCoat(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = coat.rawValue
            item.state = model.coat == coat ? .on : .off
        }
        menu.addItem(.separator())
        let scale = NSMenuItem()
        scale.view = PetScaleControl(model: model)
        menu.addItem(scale)
        menu.addItem(.separator())
        let placement = menu.addItem(withTitle: model.isOnDesktop ? "回到屏幕边缘" : "停在桌面",
                                     action: #selector(togglePlacement), keyEquivalent: "")
        placement.target = self
        menu.addItem(withTitle: "查看任务", action: #selector(openTasks), keyEquivalent: "").target = self
        return menu
    }

    @objc private func chooseCoat(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let coat = PetCoat(rawValue: raw) else { return }
        model.selectCoat(coat)
    }

    @objc private func togglePlacement() {
        if model.isOnDesktop { model.dock() } else { model.stayOnDesktop() }
    }

    @objc private func openTasks() { model.openTasks() }

    private func restorePlacement() {
        if model.isOnDesktop, let point = model.savedDesktopPosition,
           let screen = screenContaining(point) {
            placeDesktop(at: point, on: screen, remember: true)
        } else {
            placeAtEdge()
            if model.isOnDesktop { leaveEdge(from: .rest) }
        }
    }

    private func screenContaining(_ point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) } ?? self.screen ?? NSScreen.main
    }

    func placeAtEdge() {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard let screen = screenContaining(center) else { return }
        let safe = screen.visibleFrame
        let savedY = model.preferences?.object(forKey: "petY") as? Double
        let y = min(max(CGFloat(savedY ?? Double(safe.minY + safe.height * 0.25)), safe.minY), max(safe.minY, safe.maxY - model.size.height))
        let x = model.edge == .right ? screen.frame.maxX - model.size.width : screen.frame.minX
        setFrameOrigin(CGPoint(x: x, y: y))
        lastActive = false
    }

    func leaveEdge(from previousPose: HeadPose) {
        guard let screen = self.screen ?? NSScreen.main else { return }
        let safe = screen.visibleFrame
        let size = model.petSize(for: .full)
        let x = model.edge == .right ? safe.maxX - 30 - size.width : safe.minX + 30
        let y = frame.minY + model.headRect(for: previousPose).maxY - size.height
        placeDesktop(at: CGPoint(x: x, y: y), on: screen, remember: true)
    }

    private func placeDesktop(at requested: CGPoint, on screen: NSScreen, remember: Bool) {
        let safe = screen.visibleFrame
        let size = model.petSize(for: .full)
        // The entire pet and the bubble above it stay usable, including after a monitor disconnects.
        let x = min(max(requested.x, safe.minX + 2), safe.maxX - size.width - 2)
        let y = min(max(requested.y, safe.minY + 2), safe.maxY - size.height - 34)
        let petOrigin = CGPoint(x: x, y: y)
        let preferredX = x + size.width / 2 >= safe.midX ? model.size.width - size.width - 7 : 7
        let origin = CGPoint(x: min(max(x - preferredX, safe.minX), max(safe.minX, safe.maxX - model.size.width)),
                             y: min(max(y - 12, safe.minY), max(safe.minY, safe.maxY - model.size.height)))
        model.desktopLocalOrigin = CGPoint(x: x - origin.x, y: y - origin.y)
        setFrameOrigin(origin)
        if remember { model.saveDesktopPosition(petOrigin) }
    }

    private func trackMouse() {
        guard isVisible, !model.dragging, !showingPetMenu else { return }
        let point = CGPoint(x: NSEvent.mouseLocation.x - frame.minX, y: NSEvent.mouseLocation.y - frame.minY)
        updatePointer(at: point)
    }

    /// Use the same input path for timer tracking and native interaction tests.
    func updatePointer(at point: CGPoint) {
        model.updateGaze(at: point)
        let insideWindow = CGRect(origin: .zero, size: model.size).contains(point)
        let onCard = model.showPanel && model.cardRect.contains(point)
        let pose = model.pose
        let onPet = insideWindow && hitsPet(at: point, pose: pose)
        let onBubble = model.mood != .idle && model.bubbleRect(for: pose).contains(point)
        // Keep the original resting pixels active as the hovered pose slides out.
        let onRestingPet = insideWindow && pose == .hover && hitsPet(at: point, pose: .rest)
        let onRestingBubble = pose == .hover && model.mood != .idle && model.bubbleRect(for: .rest).contains(point)
        let onFace = pose == .full ? (onPet && hitsPet(at: point, pose: pose, faceOnly: true))
                                   : (onPet || (model.pointerOnFace && onRestingPet))
        model.updateFaceHover(insideWindow && !onCard && !onBubble && onFace)
        let active = insideWindow && (onPet || onBubble || onRestingPet || onRestingBubble || onCard)
        ignoresMouseEvents = !active
        if active != lastActive {
            lastActive = active
            model.hover(active)
        }
    }

    private func hitsPet(at point: CGPoint, pose: HeadPose, faceOnly: Bool = false) -> Bool {
        let rect = model.headRect(for: pose)
        guard rect.contains(point) else { return false }
        let bitmap = faceOnly ? HeadArtwork.image(model.coat.assetPrefix + "full-face-mask")
                              : HeadArtwork.sprite(for: pose, coat: model.coat, animated: !model.reduceMotion)
        let relativeX = (point.x - rect.minX) / rect.width
        let imageX = model.edge == .left ? 1 - relativeX : relativeX
        let x = min(bitmap.pixelsWide - 1, Int(imageX * CGFloat(bitmap.pixelsWide)))
        let y = min(bitmap.pixelsHigh - 1, Int((rect.maxY - point.y) / rect.height * CGFloat(bitmap.pixelsHigh)))
        return (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2
    }

    func drag(to mouse: CGPoint, translation: CGSize) {
        if grabOffset == nil {
            // SwiftUI reports the translation after the drag threshold in a Y-down space.
            let start = CGPoint(x: mouse.x - translation.width, y: mouse.y + translation.height)
            let original = model.petRect.offsetBy(dx: frame.minX, dy: frame.minY)
            let size = model.petSize(for: .full)
            grabOffset = CGPoint(x: min(max(start.x - original.minX, 0), size.width),
                                 y: min(max(size.height - (original.maxY - start.y), 0), size.height))
            model.dragging = true
            model.becomeDesktopPet()
        }
        guard let offset = grabOffset, let screen = screenContaining(mouse) else { return }
        placeDesktop(at: CGPoint(x: mouse.x - offset.x, y: mouse.y - offset.y), on: screen, remember: false)
    }

    func finishDrag(at mouse: CGPoint) {
        defer { model.dragging = false; grabOffset = nil }
        guard let offset = grabOffset, let screen = screenContaining(mouse) else { return }
        let distanceLeft = abs(mouse.x - screen.frame.minX)
        let distanceRight = abs(screen.frame.maxX - mouse.x)
        if min(distanceLeft, distanceRight) <= 12 {
            model.preferences?.set(Double(mouse.y - 32), forKey: "petY")
            model.dock(distanceLeft < distanceRight ? .left : .right)
        } else {
            placeDesktop(at: CGPoint(x: mouse.x - offset.x, y: mouse.y - offset.y), on: screen, remember: true)
        }
    }

    func resizePet(from previous: CGRect) {
        guard model.isOnDesktop, let screen = self.screen ?? NSScreen.main else { return }
        let size = model.petSize(for: .full)
        let origin = CGPoint(x: frame.minX + previous.midX - size.width / 2,
                             y: frame.minY + previous.minY)
        placeDesktop(at: origin, on: screen, remember: true)
    }
}
