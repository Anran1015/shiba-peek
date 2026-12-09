import AppKit
import SwiftUI

enum PetMode: String, CaseIterable {
    case edge = "一边儿去"
    case rest = "趴下休息"
    case wander = "找自由"
    case fetch = "接球"
    case solo = "自己玩球"
    case nap = "打个盹"

    static var groupTitle: String { L10n.text("活动模式", "Activities") }

    var title: String {
        switch self {
        case .edge: return L10n.text(rawValue, "Dock to edge")
        case .rest: return L10n.text(rawValue, "Rest here")
        case .wander: return L10n.text(rawValue, "Wandering")
        case .fetch: return L10n.text(rawValue, "Play fetch")
        case .solo: return L10n.text(rawValue, "Solo play")
        case .nap: return L10n.text(rawValue, "Take a nap")
        }
    }
}

/// Transparent all-Spaces panel with pixel hit-testing, adapted from
/// CalebLiu/diy-ai-desktop-pet (MIT). No Accessibility or Screen Recording access.
@MainActor
final class PetWindow: NSPanel {
    let model: PetModel
    let releaseReminders: ReleaseReminders
    private var tracking: Timer?
    private var walk = DesktopWalk()
    private var screenRim = ScreenRimRoute()
    private var lastBlockedAtX: CGFloat?
    private var ledgeRoute: WindowLedgeRoute?
    private var ledgeWindows: [LedgeWindow] = []
    private var nextWindowSample: TimeInterval = 0
    var visibleLedges: (NSScreen) -> [LedgeWindow] = LedgeWindow.visible(on:)
    private var previousTick = ProcessInfo.processInfo.systemUptime
    private var screenObserver: NSObjectProtocol?
    private var grabOffset: CGPoint?
    private var lastActive = false
    private var showingPetMenu = false
    private var dockHoverStart: TimeInterval?
    private var dockHoverConsumed = false
    private var petMouseDown = false
    private var headPressOrigin: CGPoint?
    private var secondHeadPress = false
    private var pendingHeadTap: Task<Void, Never>?
    private var patCursorHidden = false
    private var outsideLocal: Any?
    private var outsideGlobal: Any?

    /// Observe clicks only while the card is on screen. Other apps receive their original click.
    func updateTaskCardMonitoring() {
        guard model.showPanel && isVisible else { removeTaskCardMonitors(); return }
        guard outsideLocal == nil else { return }
        let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideLocal = NSEvent.addLocalMonitorForEvents(matching: buttons) { [weak self] event in
            MainActor.assumeIsolated { self?.taskCardMouseDown(in:event.window, at:event.locationInWindow, type:event.type) }
            return event
        }
        outsideGlobal = NSEvent.addGlobalMonitorForEvents(matching: buttons) { [weak self] _ in
            // This click was delivered to another app, including through the transparent panel.
            MainActor.assumeIsolated { self?.model.dismissTasks() }
        }
    }

    func taskCardMouseDown(in target: NSWindow?, at point: CGPoint, type: NSEvent.EventType) {
        guard model.showPanel, isVisible else { return }
        if target === self {
            if model.cardRect.contains(point) { return }
            // The dog and badge toggle on mouse-up. Closing on mouse-down too
            // would let a single click reopen the card and interfere with dragging.
            if type == .leftMouseDown && (hitsPet(at:point,pose:model.pose) ||
                   (model.mood != .idle && model.badgeRect.contains(point))) { return }
        }
        model.dismissTasks()
    }

    private func removeTaskCardMonitors() {
        if let outsideLocal { NSEvent.removeMonitor(outsideLocal); self.outsideLocal = nil }
        if let outsideGlobal { NSEvent.removeMonitor(outsideGlobal); self.outsideGlobal = nil }
    }
    private(set) var fetchGame: FetchGameWindow?

    var currentMode: PetMode {
        if let game = fetchGame { return game.mode == .fetch ? .fetch : .solo }
        if model.roaming { return .wander }
        if model.isDocked { return .edge }
        return model.isNapping ? .nap : .rest
    }

    init(model: PetModel, releaseReminders: ReleaseReminders? = nil) {
        self.model = model
        self.releaseReminders = releaseReminders ?? ReleaseReminders()
        self.releaseReminders.recordUsage = { [weak model] in model?.usage?.record($0) }
        super.init(contentRect: CGRect(origin: .zero, size: model.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        isReleasedWhenClosed = false; level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hidesOnDeactivate = false; ignoresMouseEvents = true
        model.window = self
        let host = NSHostingView(rootView: PetScene(model: model))
        host.frame = CGRect(origin: .zero, size: model.size)
        acceptsMouseMovedEvents = true
        host.addTrackingArea(NSTrackingArea(rect:.zero, options:[.activeAlways, .inVisibleRect, .mouseMoved], owner:self, userInfo:nil))
        contentView = host
        restorePlacement()
        resetWalk()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.restorePlacement() } }
    }
    func resetWalk() {
        clearLedgeRoute()
        walk = DesktopWalk(facingRight: model.roaming ? model.walkFacesRight : model.edge == .left)
        previousTick = ProcessInfo.processInfo.systemUptime
        tracking?.invalidate()
        tracking = Timer.scheduledTimer(withTimeInterval: model.roaming ? 1.0 / 30 : 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackMouse() }
        }
    }

    override func close() {
        resetHeadInput()
        removeTaskCardMonitors()
        fetchGame?.close()
        tracking?.invalidate()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        super.close()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func orderFrontRegardless() {
        super.orderFrontRegardless()
        updateTaskCardMonitoring()
        model.acknowledgeOpenCardIfVisible()
    }

    override func orderOut(_ sender: Any?) {
        resetHeadInput()
        if model.presentation == .dockedTasks { model.closeTasks() }
        dockHoverStart = nil; dockHoverConsumed = false
        removeTaskCardMonitors()
        model.cancelCuriosity()
        model.soloIdle.interrupt()
        model.stopBlink()
        model.updateFaceHover(false)
        model.centerGaze()
        super.orderOut(sender)
    }

    override func sendEvent(_ event: NSEvent) {
        // A fast out-and-back can happen entirely between the 50 ms idle ticks.
        if event.type == .mouseMoved && isVisible && model.isOnDesktop && !model.roaming {
            let point = event.locationInWindow
            sampleCuriosity(at:point,time:event.timestamp,onPet:hitsPet(at:point,pose:model.pose),
                            blocked:(model.showPanel && model.cardRect.contains(point)) ||
                                    (model.mood != .idle && model.badgeRect.contains(point)))
        }
        if event.type == .leftMouseDown {
            let p = event.locationInWindow
            petMouseDown = hitsPet(at: p, pose: model.pose) || (model.mood != .idle && model.badgeRect.contains(p))
        } else if event.type == .leftMouseUp { petMouseDown = false }
        if requestsPetMenu(event), let host = contentView {
            resetHeadInput()
            model.closeTasks()
            model.cancelCuriosity()
            model.soloIdle.interrupt()
            showingPetMenu = true
            defer { showingPetMenu = false; trackMouse() }
            NSMenu.popUpContextMenu(makePetMenu(), with: event, for: host)
            return
        }
        if handleHeadPress(event) { return }
        super.sendEvent(event)
    }

    private func acceptsHeadPat(at point: CGPoint) -> Bool {
        model.canPatHead && !(model.showPanel && model.cardRect.contains(point)) &&
            !(model.mood != .idle && model.badgeRect.contains(point)) && hitsPet(at: point, pose: .full, faceOnly: true)
    }

    // Only the resting head needs single/double arbitration. Keep its original drag threshold
    // and let the task card, badge and body continue to receive their own clicks.
    private func handleHeadPress(_ event: NSEvent) -> Bool {
        let point = event.locationInWindow
        switch event.type {
        case .leftMouseDown:
            let isSecond = pendingHeadTap != nil && event.clickCount > 1
            cancelPendingHeadTap()
            guard acceptsHeadPat(at: point) else { return false }
            headPressOrigin = convertPoint(toScreen: point)
            secondHeadPress = isSecond
            return true
        case .leftMouseDragged:
            guard let start = headPressOrigin else { return false }
            let mouse = convertPoint(toScreen: point)
            let delta = CGSize(width: mouse.x - start.x, height: start.y - mouse.y)
            if model.dragging || hypot(delta.width, delta.height) >= 5 {
                drag(to: mouse, translation: delta)
            }
            return true
        case .leftMouseUp:
            guard headPressOrigin != nil else { return false }
            headPressOrigin = nil
            if model.dragging { finishDrag(at: convertPoint(toScreen: point)); return true }
            guard acceptsHeadPat(at: point) else { return true }
            if secondHeadPress {
                model.startHeadPat(showHand: true)
                updatePatCursor(at: point)
            } else {
                pendingHeadTap = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval)) } catch { return }
                    guard let self else { return }
                    self.pendingHeadTap = nil
                    if self.isVisible && self.model.canPatHead { self.model.tap() }
                }
            }
            return true
        default: return false
        }
    }

    func restorePatCursor() {
        if patCursorHidden { NSCursor.unhide(); patCursorHidden = false }
    }

    private func updatePatCursor(at point: CGPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let start = model.headPatStartedAt else { restorePatCursor(); return }
        let show = acceptsHeadPat(at: point) && HeadPatArtwork.handIsVisible(at: time - start, reducedMotion: model.reduceMotion)
        model.trackPatHand(show)
        if show && !patCursorHidden { NSCursor.hide(); patCursorHidden = true }
        else if !show { restorePatCursor() }
    }

    func cancelPendingHeadTap() {
        pendingHeadTap?.cancel()
        pendingHeadTap = nil
    }

    private func resetHeadInput() {
        cancelPendingHeadTap()
        headPressOrigin = nil
        petMouseDown = false
        model.cancelHeadPat()
    }

    func requestsPetMenu(_ event: NSEvent) -> Bool {
        guard event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return false }
        let point = event.locationInWindow
        return hitsPet(at: point, pose: model.pose) || (model.pose == .hover && hitsPet(at: point, pose: .rest))
    }

    func showPetMenu() {
        guard let host = contentView else { return }
        resetHeadInput()
        model.closeTasks()
        model.cancelCuriosity()
        model.soloIdle.interrupt()
        let rect = model.petRect.intersection(host.bounds)
        let point = host.convert(CGPoint(x: rect.midX, y: rect.midY), from: nil)
        showingPetMenu = true
        defer { showingPetMenu = false; trackMouse() }
        makePetMenu().popUp(positioning: nil, at: point, in: host)
    }

    func makePetMenu(includeLanguage: Bool = true) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let source = NSMenuItem(title: TaskSource.menuTitle, action: nil, keyEquivalent: "")
        source.view = PetTaskSourceControl(model: model) { [weak self, weak menu] in
            if let menu { self?.refreshDevBoxSetting(in: menu) }
        }
        menu.addItem(source)
        let devBox = NSMenuItem(title: L10n.text("Dev Box 审批…", "Dev Box approvals…"), action: #selector(editDevBoxAlias), keyEquivalent: "")
        devBox.target = self
        menu.addItem(devBox)
        refreshDevBoxSetting(in: menu)
        addAppearance(to: menu)
        menu.addItem(.separator())
        let modes = NSMenuItem(title: PetMode.groupTitle, action: nil, keyEquivalent: "")
        modes.view = PetModeControl(selected: currentMode) { [weak self] mode in self?.chooseMode(mode) }
        menu.addItem(modes)
        menu.addItem(.separator())
        releaseReminders.addItems(to: menu)
        menu.addItem(makeUsageSetting())
        if includeLanguage {
            menu.addItem(.separator())
            addLanguage(to: menu)
        }
        return menu
    }

    func refreshDevBoxSetting(in menu: NSMenu) {
        menu.items.first { $0.action == #selector(editDevBoxAlias) }?.isHidden = model.taskSource != .codex
    }

    @objc private func editDevBoxAlias() {
        guard model.taskSource == .codex else { return }
        let alert = NSAlert()
        alert.messageText = L10n.text("Dev Box 审批", "Dev Box approvals")
        alert.informativeText = L10n.text("Codex 连接这台主机期间，允许柴柴使用这个 SSH 配置读取当前账户的待审批任务。清空别名即可关闭。",
                                         "While Codex is connected, allow Shiba Peek to use this SSH profile to check pending approvals for your account. Clear the alias to turn this off.")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        let label = L10n.text("Codex 使用的 SSH 主机别名", "SSH host alias used by Codex")
        input.placeholderString = label
        input.setAccessibilityLabel(label)
        input.stringValue = model.devBoxAlias ?? ""
        alert.accessoryView = input
        alert.addButton(withTitle: L10n.text("保存", "Save"))
        alert.addButton(withTitle: L10n.text("取消", "Cancel")).keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = input
        while alert.runModal() == .alertFirstButtonReturn {
            if model.setDevBoxAlias(input.stringValue) { break }
            alert.informativeText = L10n.text("请输入有效的 SSH 主机别名，或清空以关闭。", "Enter a valid SSH host alias or clear the field to turn this off.")
        }
    }

    func addLanguage(to menu: NSMenu) {
        let language = NSMenuItem(title: "Language / 语言", action: nil, keyEquivalent: "")
        let choices = NSMenu(title: language.title)
        let names: [(LanguagePreference, String)] = [
            (.system, L10n.text("跟随系统", "Use System Language")), (.english, "English"), (.chinese, "简体中文"),
        ]
        for (preference, name) in names {
            let item = choices.addItem(withTitle: name, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preference
            item.state = preference == AppLanguage.preference ? .on : .off
        }
        language.submenu = choices
        menu.addItem(language)
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let preference = sender.representedObject as? LanguagePreference else { return }
        let changed = preference != AppLanguage.preference
        AppLanguage.select(preference)
        if changed { model.usage?.recordLanguage(preference) }
    }

    private func addAppearance(to menu: NSMenu) {
        let coat = NSMenuItem()
        coat.view = PetCoatControl(model: model)
        menu.addItem(coat)
        let scale = NSMenuItem()
        scale.view = PetScaleControl(model: model)
        menu.addItem(scale)
    }

    private func chooseMode(_ mode: PetMode) {
        model.soloIdle.interrupt()
        if mode == .solo { fetchGame?.keepPlayingSolo() }
        if mode != currentMode {
            // Capture the visible pet's location before closing a fetch game or a task card.
            let petCenter = convertPoint(toScreen: CGPoint(x: model.petRect.midX, y: model.petRect.midY))
            let position = fetchGame.flatMap { $0.ready ? $0.foot : nil } ?? petCenter
            fetchGame?.close()
            model.closeTasks()
            switch mode {
            case .edge:
                let targetScreen = screenContaining(position)
                let edge = targetScreen.map { position.x < $0.frame.midX ? PetModel.Edge.left : .right }
                model.dock(edge, on: targetScreen)
                model.usage?.record(.dock)
            case .rest:
                if model.roaming { model.restFromRoaming() }
                else if model.isDocked { model.stayOnDesktop() }
                else { model.touchPet() }
                model.usage?.record(.rest)
            case .wander:
                if !model.roaming { model.toggleRoaming() }
            case .fetch, .solo:
                if model.roaming { model.restFromRoaming() }
                if mode == .solo && model.isDocked { model.stayOnDesktop() }
                startFetch(mode == .solo ? .manualSolo : .fetch)
            case .nap: model.startNap()
            }
        }
        if let game = fetchGame { game.present() } else { orderFrontRegardless() }
    }

    func makeUsageSetting() -> NSMenuItem {
        let item = NSMenuItem(title: L10n.text("匿名使用统计", "Anonymous usage statistics"), action: #selector(toggleUsage(_:)), keyEquivalent: "")
        item.target = self
        item.state = model.usage?.enabled == true ? .on : .off
        item.toolTip = L10n.text("按天汇总动作、毛色和大小。关闭会清空待发送统计。", "Share daily activity, coat and size totals. Turning this off clears pending statistics.")
        return item
    }

    func refreshUsage(in menu: NSMenu) {
        menu.items.first { $0.action == #selector(toggleUsage(_:)) }?.state = model.usage?.enabled == true ? .on : .off
    }

    @objc private func toggleUsage(_ item: NSMenuItem) {
        guard let usage = model.usage else { return }
        do { try usage.setEnabled(!usage.enabled) } catch { NSAlert(error: error).runModal() }
        item.state = usage.enabled ? .on : .off
    }

    private func startFetch(_ mode: FetchSessionMode) {
        model.touchPet()
        guard let screen = self.screen ?? NSScreen.main else { return }
        let start = model.headRect(for: .full).offsetBy(dx: frame.minX, dy: frame.minY)
        let restoreVisibility = isVisible
        guard let game = FetchGameWindow(model: model, screen: screen, petRect: start, mode: mode, onReady: { [weak self] in
            self?.orderOut(nil)
        }, openTasks: { [weak self] in
            guard let self else { return }
            self.fetchGame?.close()
            self.model.openTasks()
            self.orderFrontRegardless()
        }, onClose: { [weak self] in
            guard let self else { return }
            let automatic = self.fetchGame?.mode == .automaticSolo
            let movedHome = automatic ? nil : self.fetchGame?.movedHome
            self.fetchGame = nil
            self.model.touchPet()
            self.model.soloIdle.restAfterPlay()
            if let foot = movedHome, let screen = self.screenContaining(foot) {
                // Only an intentional drag of the idle game dog changes its home. Decouple the
                // journey from saved placement when the user simply moves a chasing dog.
                if !self.model.isOnDesktop { self.model.becomeDesktopPet() }
                if self.model.roaming { self.resetWalk() }
                let size = self.model.petSize(for: .full)
                let origin: CGPoint
                if self.model.roaming {
                    origin = CGPoint(x:foot.x-size.width/2,y:foot.y)
                } else {
                    let scale = self.model.scale
                    let faceX = foot.x + (self.model.walkMirrored ? 1 : -1) * 38 * HeadPose.headWidth * scale / 86
                    let faceInset = 72.0 / 3 * scale
                    origin = CGPoint(x:self.model.walkMirrored ? faceX+faceInset-size.width : faceX-faceInset,
                                     y:foot.y-14.0/3*scale)
                }
                self.placeDesktop(at:origin,on:screen,remember:true)
            }
            if restoreVisibility { self.orderFrontRegardless() }
        }) else {
            guard mode != .automaticSolo else { model.soloIdle.restAfterPlay(); return }
            let alert = NSAlert()
            alert.messageText = L10n.text("找不到接球游戏资源", "The fetch game files are missing")
            alert.informativeText = L10n.text("请重新安装完整的 Shiba Peek 应用。", "Reinstall Shiba Peek to restore the game files.")
            alert.runModal()
            return
        }
        fetchGame = game
    }

    private func clearLedgeRoute(keepHeldPose: Bool = false) {
        screenRim = ScreenRimRoute()
        lastBlockedAtX = nil
        ledgeRoute = nil
        ledgeWindows = []
        nextWindowSample = 0
        if !keepHeldPose { model.displayWalk(frame: nil, facingRight: model.walkFacesRight) }
    }

    var roamingNeedsGround: Bool {
        ledgeRoute != nil || screenRim.section != .horizontal || screenRim.onTop
    }

    func settleForRest(from previous: CGRect, onGround: Bool) {
        guard let screen = self.screen ?? NSScreen.main else { return }
        let size = model.petSize(for: .full)
        let origin = CGPoint(x: frame.minX + previous.midX - size.width / 2,
                             y: onGround ? screen.visibleFrame.minY + 2 : frame.minY + previous.minY)
        placeDesktop(at: origin, on: screen, remember: true)
    }

    private func restorePlacement() {
        clearLedgeRoute()
        walk = DesktopWalk(facingRight: model.roaming ? model.walkFacesRight : model.edge == .left)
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

    func placeAtEdge(on target: NSScreen? = nil) {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard let screen = target ?? screenContaining(center) else { return }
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
        let topClearance: CGFloat = model.roaming ? 2 : 34
        let y = min(max(requested.y, safe.minY + 2), safe.maxY - size.height - topClearance)
        model.placeBadge(below: model.roaming && y + size.height + 33 > safe.maxY)
        let petOrigin = CGPoint(x: x, y: y)
        let preferredX = x + size.width / 2 >= safe.midX ? model.size.width - size.width - 7 : 7
        let origin = CGPoint(x: min(max(x - preferredX, safe.minX), max(safe.minX, safe.maxX - model.size.width)),
                             y: min(max(y - 12, safe.minY), max(safe.minY, safe.maxY - model.size.height)))
        setFrameOrigin(origin)
        model.desktopLocalOrigin = CGPoint(x: x - frame.minX, y: y - frame.minY)
        if remember { model.saveDesktopPosition(petOrigin) }
    }

    private func trackMouse() {
        let time = ProcessInfo.processInfo.systemUptime
        let elapsed = time - previousTick
        previousTick = time
        if petMouseDown && NSEvent.pressedMouseButtons & 1 == 0 { petMouseDown = false }
        if isVisible && !model.dragging && !showingPetMenu { model.advanceNap(at: time) }
        model.updateTail(at: time, visible: isVisible)
        model.advanceAwakeBlink(at: time, visible: isVisible && !showingPetMenu)
        guard isVisible, !model.dragging, !showingPetMenu else { model.cancelCuriosity(); model.soloIdle.interrupt(); return }
        let point = CGPoint(x: NSEvent.mouseLocation.x - frame.minX, y: NSEvent.mouseLocation.y - frame.minY)
        updatePointer(at: point, time: time)
        advanceSoloIdle(at: time)
        advanceWalk(elapsed: elapsed)
    }

    func advanceSoloIdle(at time: TimeInterval) {
        let eligible = isVisible && !NSApp.isHidden && fetchGame == nil && model.allowsAutomaticPlay
            && !lastActive && !petMouseDown && !showingPetMenu
        if model.soloIdle.advance(at: time, eligible: eligible, sleeping: model.isNapping) {
            startFetch(.automaticSolo)
            fetchGame?.present()
        }
    }

    func advanceWalk(elapsed: TimeInterval) {
        guard model.roaming, !model.dragging else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard !model.showPanel, !petMouseDown, !showingPetMenu, !model.reduceMotion,
              let screen = self.screen ?? NSScreen.main else {
            if model.ledgeFrame == nil && model.rimBlend == nil { model.displayWalk(frame: nil, facingRight: model.walkFacesRight, inverted: model.walkInverted) }
            return
        }
        let safe = screen.visibleFrame
        let rect = model.petRect.offsetBy(dx: frame.minX, dy: frame.minY)
        let area = CGRect(x: safe.minX+2, y: safe.minY+2, width: max(0,safe.width-4), height: max(0,safe.height-4))
        if screenRim.section != .horizontal {
            let sample = screenRim.advance(area: area, scale: model.scale, elapsed: elapsed)
            model.displayWalk(frame: nil, facingRight: sample.mirrored, ledge: sample.wallFrame, blend: sample.blend, inverted: sample.inverted)
            placeDesktop(at: sample.rect.origin, on: screen, remember: false)
            if screenRim.section == .horizontal { walk.face(right: sample.mirrored) }
            return
        }
        let limits = CGRect(origin: area.origin, size: CGSize(width: max(0,area.width-rect.width), height: max(0,area.height-rect.height)))
        if now >= nextWindowSample {
            ledgeWindows = visibleLedges(screen)
            nextWindowSample = now + 0.45
        }
        var routeElapsed = elapsed
        if ledgeRoute == nil {
            let next = walk.advance(from: rect.origin, in: limits, scale: model.scale, elapsed: elapsed)
            switch WindowLedgeRoute.encounter(stepFrom: rect.origin, to: next, size: rect.size,
                                             screen: safe, scale: model.scale, windows: ledgeWindows, inverted: screenRim.onTop) {
            case .clear:
                model.displayWalk(frame: walk.frame, facingRight: walk.facingRight, inverted: screenRim.onTop)
                if next != rect.origin { placeDesktop(at: next, on: screen, remember: false) }
                if let blocked = lastBlockedAtX, abs(next.x-blocked)>2 { lastBlockedAtX = nil }
                if walk.reachedEdge && !screenRim.start(at: next.y, right: walk.facingRight, area: area, scale: model.scale) {
                    walk.face(right: !walk.facingRight)
                }
                return
            case .blocked:
                // If both headings are blocked at this exact point, keep facing
                // the last barrier until the next window sample opens a path.
                if lastBlockedAtX != rect.minX { walk.face(right: !walk.facingRight) }
                lastBlockedAtX = rect.minX
                model.displayWalk(frame: nil, facingRight: walk.facingRight, inverted: screenRim.onTop)
                return
            case .climb(let route):
                ledgeRoute = route
                lastBlockedAtX = nil
            }
            // Show the exact crossing point before advancing the grip animation.
            routeElapsed = 0
        }
        if var route = ledgeRoute {
            let foot = CGPoint(x: rect.midX, y: rect.minY)
            let sample = route.advance(windows: ledgeWindows, elapsed: routeElapsed, foot: foot)
            model.displayWalk(frame: sample.walkFrame, facingRight: sample.mirrored, ledge: sample.ledgeFrame)
            let origin: CGPoint
            if let index = sample.ledgeFrame {
                origin = LedgeArt.rect(frame: index, anchor: sample.position, mirrored: sample.mirrored, scale: model.scale).origin
            } else {
                origin = CGPoint(x: sample.position.x - model.petSize(for: .full).width / 2, y: sample.position.y)
            }
            placeDesktop(at: origin, on: screen, remember: false)
            if sample.finished {
                ledgeRoute = nil
            } else { ledgeRoute = route }
        }
    }

    /// Use the same input path for timer tracking and native interaction tests.
    func updatePointer(at point: CGPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        updatePatCursor(at: point, time: time)
        model.updateGaze(at: point, time: time)
        let insideWindow = CGRect(origin: .zero, size: model.size).contains(point)
        let onCard = model.showPanel && model.cardRect.contains(point)
        let pose = model.pose
        let onPet = insideWindow && hitsPet(at: point, pose: pose)
        let onBubble = model.mood != .idle && model.bubbleRect(for: pose).contains(point)
        sampleCuriosity(at:point,time:time,onPet:onPet,blocked:onBubble || onCard)
        // Keep the original resting pixels active as the hovered pose slides out.
        let onRestingPet = insideWindow && pose == .hover && hitsPet(at: point, pose: .rest)
        let onRestingBubble = pose == .hover && model.mood != .idle && model.bubbleRect(for: .rest).contains(point)
        trackDockHover(overDog: (onPet || onRestingPet) && !onCard && !onBubble, time: time)
        let onFace = pose == .full ? (onPet && hitsPet(at: point, pose: pose, faceOnly: true))
                                   : (onPet || (model.pointerOnFace && onRestingPet))
        model.updateFaceHover(!model.roaming && insideWindow && !onCard && !onBubble && onFace)
        let active = headPressOrigin != nil || (insideWindow && (onPet || onBubble || onRestingPet || onRestingBubble || onCard))
        ignoresMouseEvents = !active
        if active != lastActive {
            lastActive = active
            model.hover(active)
        }
    }

    private func sampleCuriosity(at point: CGPoint, time: TimeInterval, onPet: Bool, blocked: Bool) {
        if petMouseDown || showingPetMenu { model.cancelCuriosity(); return }
        let rect = model.petRect
        let sample = onPet && !blocked ? CGPoint(x:(point.x-rect.minX)*330/rect.width,
                                                  y:(rect.maxY-point.y)*189/rect.height) : nil
        model.trackCuriosity(sample, at:time, nearDog:!blocked && rect.contains(point))
    }

    private func trackDockHover(overDog: Bool, time: TimeInterval) {
        guard isVisible, model.isDocked, model.taskStatusEnabled, overDog,
              !showingPetMenu, !model.dragging, !petMouseDown, fetchGame == nil else {
            dockHoverStart = nil; dockHoverConsumed = false; return
        }
        if model.showPanel { dockHoverConsumed = true; return }
        guard !dockHoverConsumed else { return }
        guard let start = dockHoverStart, time >= start else { dockHoverStart = time; return }
        if time - start >= 0.35 {
            dockHoverConsumed = true
            model.openDockedTaskCard()
        }
    }

    private func hitsPet(at point: CGPoint, pose: HeadPose, faceOnly: Bool = false) -> Bool {
        let rect = model.headRect(for: pose)
        guard rect.contains(point) else { return false }
        if model.curiousTilt > 0 && pose == .full && !model.roaming && model.napFrame == 0 {
            let x = (point.x-rect.minX)*330/rect.width
            let local = CGPoint(x:model.walkMirrored ? 330-x : x, y:(rect.maxY-point.y)*189/rect.height)
            return HeadArtwork.hitsCuriousPose(at:local,coat:model.coat,tailFrame:model.tailMotion.atlasFrame,
                                              angle:model.artworkTilt,faceOnly:faceOnly)
        }
        let bitmap: NSBitmapImageRep
        if model.napFrame > 0 && pose == .full && !model.roaming {
            bitmap = HeadArtwork.napSprite(coat: model.coat, frame: model.napFrame, mirrored: model.walkMirrored)
        } else if model.roaming {
            if faceOnly { return false }
            bitmap = model.roamingBitmap
        } else {
            bitmap = faceOnly ? HeadArtwork.image(model.coat.assetPrefix + "full-face-mask")
                              : HeadArtwork.sprite(for: pose, coat: model.coat, tailFrame: model.tailMotion.atlasFrame)
        }
        let relativeX = (point.x - rect.minX) / rect.width
        let imageX = model.walkMirrored ? 1 - relativeX : relativeX
        let x = min(bitmap.pixelsWide - 1, Int(imageX * CGFloat(bitmap.pixelsWide)))
        let relativeY = model.roaming && model.walkInverted ? (point.y - rect.minY) / rect.height : (rect.maxY - point.y) / rect.height
        let y = min(bitmap.pixelsHigh - 1, Int(relativeY * CGFloat(bitmap.pixelsHigh)))
        return (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2
    }

    func drag(to mouse: CGPoint, translation: CGSize) {
        if grabOffset == nil {
            // SwiftUI reports the translation after the drag threshold in a Y-down space.
            let start = CGPoint(x: mouse.x - translation.width, y: mouse.y + translation.height)
            let original = model.petRect.offsetBy(dx: frame.minX, dy: frame.minY)
            model.touchPet()
            model.dragging = true
            if model.roaming {
                // Keep exactly the bitmap and the grabbed point under the pointer.
                // The old window and corner are released as soon as the drag starts.
                model.closeTasks()
                clearLedgeRoute(keepHeldPose: true)
            } else { model.becomeDesktopPet() }
            let size = model.petSize(for: .full)
            grabOffset = CGPoint(x: min(max(start.x - original.minX, 0), size.width),
                                 y: min(max(size.height - (original.maxY - start.y), 0), size.height))
        }
        guard let offset = grabOffset, let screen = screenContaining(mouse) else { return }
        placeDesktop(at: CGPoint(x: mouse.x - offset.x, y: mouse.y - offset.y), on: screen, remember: false)
    }

    func finishDrag(at mouse: CGPoint) {
        defer { model.dragging = false; grabOffset = nil }
        guard let offset = grabOffset, let screen = screenContaining(mouse) else { return }
        model.usage?.record(.drag)
        if model.roaming {
            let held = model.petRect.size
            model.displayWalk(frame: nil, facingRight: walk.facingRight)
            let stand = model.petSize(for: .full)
            let origin = CGPoint(x: mouse.x - offset.x / held.width * stand.width,
                                 y: mouse.y - offset.y / held.height * stand.height)
            placeDesktop(at: origin, on: screen, remember: true)
            model.preferences?.set(walk.facingRight, forKey: "petRoamingHeadingRight")
            previousTick = ProcessInfo.processInfo.systemUptime
            return
        }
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
        if ledgeRoute != nil || screenRim.section != .horizontal { clearLedgeRoute() }
        guard model.isOnDesktop, let screen = self.screen ?? NSScreen.main else { return }
        let size = model.petSize(for: .full)
        let origin = CGPoint(x: frame.minX + previous.midX - size.width / 2,
                             y: frame.minY + previous.minY)
        placeDesktop(at: origin, on: screen, remember: true)
    }
}
