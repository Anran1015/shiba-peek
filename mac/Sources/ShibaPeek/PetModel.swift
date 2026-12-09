import AppKit
import Combine
import SwiftUI

enum PetMood: String, CaseIterable {
    case idle, working, attention, complete, disconnected
}

/// One aggregate for the pet, the fetch overlay and the menu bar. Individual results stay in the card.
struct PetTaskBadge: Equatable {
    let mood: PetMood
    let number: Int

    init(threads: [CodexThreadActivity], connected: Bool, enabled: Bool, demo: PetMood?) {
        let pending = threads.filter { $0.status.requiresAttention }.count
        if !enabled { mood = .idle }
        else if let demo { mood = demo }
        else if connected && pending > 0 { mood = .attention }
        else if threads.contains(where: { $0.status == .awaitingReview }) { mood = .complete }
        else if !connected { mood = .disconnected }
        else if threads.contains(where: { $0.status == .running }) { mood = .working }
        else { mood = .idle }
        number = mood == .attention ? (demo == .attention ? 3 : pending) : 0
    }

    var menuSuffix: String {
        switch mood {
        case .attention: return " \(number)"
        case .working: return " ···"
        case .complete: return " ✓"
        default: return ""
        }
    }
}

/// Sample the current eyelid pose from elapsed time, even if a display frame arrives late.
struct HoverBlink {
    let start: ContinuousClock.Instant
    private static let phaseEnds: [Duration] = [20, 45, 70, 110, 150, 190].map { .milliseconds($0) }
    var end: ContinuousClock.Instant { start.advanced(by: Self.phaseEnds.last!) }

    func phase(at time: ContinuousClock.Instant) -> Int {
        let elapsed = start.duration(to: time)
        return Self.phaseEnds.firstIndex { elapsed < $0 } ?? 0
    }
}

/// Sampled by the existing pet animation clock. After a sleep, stall or hidden window,
/// schedule a fresh blink rather than playing missed blinks in a burst.
struct AwakeBlinkSchedule {
    private var due: TimeInterval?
    private var last: TimeInterval?

    mutating func shouldStart(at now: TimeInterval, eligible: Bool,
                              delay: () -> TimeInterval = { .random(in: 3...8) }) -> Bool {
        guard eligible, now.isFinite else { self = Self(); return false }
        if let last, now < last || now - last > 1 { due = nil }
        last = now
        guard let deadline = due else { due = now + delay(); return false }
        guard now >= deadline else { return false }
        due = nil
        return true
    }
}

@MainActor
final class PetModel: ObservableObject {
    @Published var threads: [CodexThreadActivity] = []
    private var completionInbox: CompletionInbox
    @Published private var completionsInOpenCard: [CodexThreadActivity] = []
    private var liveThreads: [CodexThreadActivity] = []
    private(set) var completionTrackingSince: Date

    @Published private(set) var roaming = false
    @Published private(set) var rimBlend: RimBlend?
    @Published private(set) var ledgeFrame: Int?
    @Published private(set) var walkFrame: Int?
    private var awakeTail = AwakeTail()
    @Published private(set) var tailMotion = TailMotion.still
    func updateTail(at now: TimeInterval, visible: Bool) {
        let moving = headPatStartedAt == nil && visible && pose == .full && !reduceMotion && !isNapping && napFrame == 0
        let next = awakeTail.sample(at:now,enabled:moving)
        if next != tailMotion { tailMotion = next }
    }
    var roamingBitmap: NSBitmapImageRep {
        if let blend = rimBlend { return ScreenRimArtwork.sprite(coat: coat, blend: blend, twist:tailMotion.twist) }
        if let frame = ledgeFrame { return AwakeTailArt.climbing(coat,frame,twist:tailMotion.twist) }
        return AwakeTailArt.walking(coat,walkFrame,twist:tailMotion.twist)
    }
    @Published private(set) var walkFacesRight = false
    @Published private(set) var walkInverted = false
    @Published private(set) var badgeBelow = false
    func placeBadge(below: Bool) { if badgeBelow != below { badgeBelow = below } }
    var walkMirrored: Bool { roaming ? walkFacesRight : edge == .left }
    @Published var connected = false
    @Published var connectionText = "连接 Codex…"
    @Published var attentionAvailable = false
    enum Presentation { case docked, dockedTasks, desktop, tasks }
    @Published private(set) var presentation: Presentation {
        didSet { if presentation != oldValue { window?.updateTaskCardMonitoring() } }
    }
    var isDocked: Bool { presentation == .docked || presentation == .dockedTasks }
    var isOnDesktop: Bool { !isDocked }
    var showPanel: Bool { presentation == .tasks || presentation == .dockedTasks }
    @Published var desktopLocalOrigin: CGPoint?
    @Published var hovering = false
    @Published private(set) var blink: HoverBlink?
    @Published private(set) var gaze: PetGaze = .center
    private var lastGazeSample: TimeInterval?
    private(set) var pointerOnFace = false
    @Published private(set) var headPatStartedAt: TimeInterval?
    @Published private(set) var showPatHand = false
    private var endHeadPat: Task<Void, Never>?

    var canPatHead: Bool { isOnDesktop && !roaming && !dragging && !isNapping && napFrame == 0 && window?.fetchGame == nil }

    func startHeadPat(showHand: Bool) {
        guard canPatHead else { return }
        touchPet()
        stopBlink()
        centerGaze()
        self.showPatHand = showHand
        headPatStartedAt = ProcessInfo.processInfo.systemUptime
        let duration = HeadPatArtwork.duration(reducedMotion: reduceMotion)
        endHeadPat = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            self?.cancelHeadPat()
        }
    }

    func trackPatHand(_ visible: Bool) {
        if headPatStartedAt != nil && showPatHand != visible { showPatHand = visible }
    }

    func cancelHeadPat() {
        endHeadPat?.cancel()
        endHeadPat = nil
        if headPatStartedAt != nil { headPatStartedAt = nil }
        if showPatHand { showPatHand = false }
        window?.restorePatCursor()
    }
    private var curiousGesture = CuriousHeadTilt()
    @Published private(set) var curiousTilt: CGFloat = 0
    var artworkTilt: CGFloat { walkMirrored ? -curiousTilt : curiousTilt }

    func trackCuriosity(_ point: CGPoint?, at time: TimeInterval, nearDog: Bool = false) {
        guard headPatStartedAt == nil, isOnDesktop, !roaming, !dragging, !isNapping, napFrame == 0,
              !reduceMotion, window?.fetchGame == nil else { cancelCuriosity(); return }
        let next = curiousGesture.sample(point, at: time, nearDog: nearDog)
        if next != curiousTilt { curiousTilt = next }
    }

    func cancelCuriosity() {
        curiousGesture = CuriousHeadTilt()
        if curiousTilt != 0 { curiousTilt = 0 }
    }
    @Published var edge: Edge = .right
    @Published private(set) var coat: PetCoat
    @Published private(set) var scale: CGFloat
    static let scaleRange: ClosedRange<CGFloat> = 1.25...2.50
    static let defaultScale: CGFloat = 1.5
    @Published var demo: PetMood?
    @Published var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        didSet {
            if reduceMotion != oldValue { cancelHeadPat() }
            if reduceMotion {
                cancelCuriosity()
                stopBlink()
                updateTail(at: ProcessInfo.processInfo.systemUptime, visible: false)
            }
        }
    }
    weak var window: PetWindow?
    let preferences: UserDefaults?
    private var hideTask: Task<Void, Never>?
    private var blinkTask: Task<Void, Never>?
    private var awakeBlinkSchedule = AwakeBlinkSchedule()
    @Published private(set) var taskSource: TaskSource
    var taskStatusEnabled: Bool { taskSource != .off }
    @Published private(set) var napFrame = 0
    private var touched = ProcessInfo.processInfo.systemUptime
    var soloIdle = SoloIdleClock()
    var allowsAutomaticPlay: Bool {
        guard presentation == .desktop, !reduceMotion, !roaming, !dragging, !isNapping, napFrame == 0 else { return false }
        let currentMood = mood
        return currentMood == .idle || currentMood == .disconnected
    }
    private(set) var isNapping = false
    private var napRequested = false
    private var lastRestTick: TimeInterval?
    @Published private(set) var sleepMarksFrame: Int?
    private var marksStarted: TimeInterval?
    private var napLevel: Double = 0
    private var motionSubscription: AnyCancellable?

    enum Edge: String { case left, right }
    // Room for the largest full-body sprite beside the 300-point task card.
    let size = CGSize(width: 600, height: 360)
    var dragging = false

    init(preferences: UserDefaults? = .standard, taskStatusEnabled: Bool? = nil) {
        self.preferences = preferences
        let source = taskStatusEnabled.map { $0 ? TaskSource.codex : .off } ?? TaskSource.saved(in: preferences)
        self.taskSource = source
        self.connectionText = "等待连接 " + source.title
        self.completionInbox = CompletionInbox.load(from: preferences, source: source)
        self.completionTrackingSince = (preferences?.object(forKey: source.key("petCompletionTrackingSince")) as? Date) ?? Date()
        self.coat = PetCoat(rawValue: preferences?.string(forKey: "petCoat") ?? "") ?? .black
        let savedScale = preferences?.object(forKey: "petScale") as? Double ?? Self.defaultScale
        self.scale = Self.boundedScale(savedScale)
        self.presentation = preferences?.bool(forKey: "staysOnDesktop") == true ? .desktop : .docked
        self.roaming = self.presentation == .desktop && preferences?.bool(forKey: "petRoaming") == true
        if let saved = preferences?.string(forKey: "edge"), let e = Edge(rawValue: saved) { edge = e }
        if self.taskStatusEnabled {
            preferences?.set(completionTrackingSince, forKey: source.key("petCompletionTrackingSince"))
            threads = completionInbox.rows(with: [])
        }
        if roaming {
            walkFacesRight = preferences?.object(forKey: "petRoamingHeadingRight") as? Bool ?? (edge == .left)
        }
        motionSubscription = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .map { _ in NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
            .removeDuplicates().sink { [weak self] enabled in self?.reduceMotion = enabled }
    }

    func setTaskStatusEnabled(_ enabled: Bool) {
        if enabled != taskStatusEnabled { selectTaskSource(enabled ? .codex : .off) }
    }

    func selectTaskSource(_ source: TaskSource) {
        guard source != taskSource else { return }
        closeTasks()
        demo = nil
        liveThreads = []
        connected = false
        attentionAvailable = false
        connectionText = "等待连接 " + source.title
        completionInbox = CompletionInbox.load(from: preferences, source: source)
        threads = completionInbox.rows(with: [])
        completionTrackingSince = Date()
        if source != .off { preferences?.set(completionTrackingSince, forKey: source.key("petCompletionTrackingSince")) }
        preferences?.set(source.rawValue, forKey: "petTaskSource")
        preferences?.set(source == .codex, forKey: "showCodexTaskStatus")
        taskSource = source
    }

    func receiveTaskSnapshot(_ activities: [CodexThreadActivity]) {
        guard taskStatusEnabled else { return }
        var changed = false
        for row in activities where row.status == .awaitingReview {
            if completionInbox.record(row) { changed = true }
        }
        liveThreads = activities.filter { $0.status != .awaitingReview }
        if showPanel, window?.isVisible != false, rememberVisibleCompletions() { changed = true }
        if changed { completionInbox.save(to: preferences, source: taskSource) }
        let rows = completionInbox.rows(with: liveThreads)
        if threads != rows { threads = rows }
    }

    // Acknowledge the badge but keep its rows readable throughout this visit.
    private func rememberVisibleCompletions() -> Bool {
        guard demo == nil else { return false }
        let pending = completionInbox.rows(with: [])
        guard !pending.isEmpty else { return false }
        let ids = Set(pending.map(\.id))
        completionsInOpenCard = pending + completionsInOpenCard.filter { !ids.contains($0.id) }
        return completionInbox.dismiss(pending)
    }

    func touchPet(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        window?.cancelPendingHeadTap()
        cancelHeadPat()
        cancelCuriosity()
        soloIdle.interrupt()
        touched = now
        napRequested = false
        isNapping = false
    }

    func startNap(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        window?.fetchGame?.close()
        if roaming { restFromRoaming() }
        if showPanel { closeTasks() }
        if isDocked { stayOnDesktop() }
        touchPet(at: now)
        napRequested = true
        advanceNap(at: now)
    }

    func advanceNap(at now: TimeInterval) {
        let dt = min(0.08, max(0, now - (lastRestTick ?? now - 0.05)))
        lastRestTick = now
        let parked = presentation == .desktop && !roaming && !dragging && window?.fetchGame == nil
        if !parked { napRequested = false }
        // Task activity resets the automatic idle timer; an explicit nap can coexist with its badge.
        if !parked || (mood != .idle && mood != .disconnected) { touched = now }
        let sleeping = parked && (napRequested || now - touched >= 180)
        isNapping = sleeping
        napLevel = reduceMotion ? (sleeping ? 1 : 0) : min(1, max(0, napLevel + (sleeping ? dt / 0.79 : -dt / 0.30)))
        // A menu action can arrive immediately after a tracking tick. Show its first frame now.
        if sleeping && napRequested { napLevel = max(napLevel, 1.0 / 8) }
        let next = Int((napLevel * 8).rounded())
        if napFrame != next { napFrame = next }
        if sleeping || next > 0 { cancelCuriosity(); stopBlink(); updateTail(at: now, visible: false) }
        if sleeping && next == 8 {
            let start = marksStarted ?? now
            marksStarted = start
            // The first second introduces the letters. Subsequent 3.8 s cycles overlap at the seam.
            let tick = Int(max(0, now - start) * 20)
            let index = (tick < 20 ? tick : 20 + (tick - 20) % 76) + (reduceMotion ? 96 : 0)
            if sleepMarksFrame != index { sleepMarksFrame = index }
        } else {
            marksStarted = nil
            if sleepMarksFrame != nil { sleepMarksFrame = nil }
        }
    }

    var taskBadge: PetTaskBadge {
        PetTaskBadge(threads: threads, connected: connected, enabled: taskStatusEnabled, demo: demo)
    }
    var attentionCount: Int { threads.filter { $0.status.requiresAttention }.count }
    var runningCount: Int { threads.filter { $0.status == .running }.count }
    var mood: PetMood { taskBadge.mood }
    var badgeNumber: Int { taskBadge.number }
    /// Geometry is adapted from DIY AI Desktop Pet's edge docking and hit-testing.
    /// Keep the window inside a single screen; clip only the pet, avoiding bleed onto another display.
    var pose: HeadPose { isOnDesktop ? .full : ((hovering || showPanel) ? .hover : .rest) }
    var petRect: CGRect { headRect(for: pose) }

    func selectCoat(_ value: PetCoat) {
        coat = value
        window?.fetchGame?.updateAppearance()
        preferences?.set(value.rawValue, forKey: "petCoat")
    }

    private static func boundedScale(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return defaultScale }
        return min(max(value, scaleRange.lowerBound), scaleRange.upperBound)
    }

    func resize(to value: CGFloat) {
        let next = Self.boundedScale(value)
        guard scale != next else { return }
        let previousRect = petRect
        scale = next
        window?.resizePet(from: previousRect)
        window?.fetchGame?.updateAppearance()
        preferences?.set(Double(next), forKey: "petScale")
    }

    func petSize(for pose: HeadPose) -> CGSize {
        if pose == .full && roaming {
            if rimBlend != nil {
                let size = ScreenRimRoute.blendSize
                return CGSize(width: size.width*scale,height: size.height*scale)
            }
            if let frame = ledgeFrame {
                return LedgeArt.rect(frame: frame, anchor: .zero, mirrored: false, scale: scale).size
            }
            let sprite = HeadArtwork.walkSprite(coat: coat, frame: nil)
            let size = PetArtworkScale.walkingSize(width: sprite.pixelsWide, height: sprite.pixelsHigh)
            return CGSize(width: size.width * scale, height: size.height * scale)
        }
        return CGSize(width: pose.size.width * scale, height: pose.size.height * scale)
    }

    func headRect(for pose: HeadPose) -> CGRect {
        let petSize = petSize(for: pose)
        if pose == .full, let origin = desktopLocalOrigin {
            return CGRect(origin: origin, size: petSize)
        }
        let inset: CGFloat = pose == .full ? 7 : 0
        let rightX = size.width - inset - pose.exposedWidth * scale
        let x = edge == .right ? rightX : size.width - rightX - petSize.width
        return CGRect(origin: CGPoint(x: x, y: 12), size: petSize)
    }

    var releaseStarRect: CGRect {
        let pet = petRect
        let side = ReleaseStar.target
        let pin: CGPoint
        if isDocked {
            // Fixed inset keeps the pin clickable as the head peeks out.
            pin = CGPoint(x: edge == .left ? side / 2 : size.width - side / 2, y: pet.maxY - side / 2)
        } else if roaming {
            pin = BeretPins.walking(self, in: pet)
        } else if let start = headPatStartedAt {
            let offset = HeadPatArtwork.beretOffset(at: ProcessInfo.processInfo.systemUptime - start, reducedMotion: reduceMotion)
            let x = (99 + offset.width) / 330
            pin = CGPoint(x: pet.minX + pet.width * (walkMirrored ? 1 - x : x),
                          y: pet.maxY - pet.height * (26 + offset.height) / 189)
        } else {
            let angle = artworkTilt * .pi / 180
            let x = 76 + 23*cos(angle) + 106*sin(angle)
            let y = 132 + 23*sin(angle) - 106*cos(angle)
            pin = CGPoint(x: pet.minX + pet.width * (walkMirrored ? 1 - x/330 : x/330), y: pet.maxY - pet.height*y/189)
        }
        return CGRect(x: min(max(0, pin.x - side / 2), size.width - side),
                      y: min(max(0, pin.y - side / 2), size.height - side), width: side, height: side)
    }

    var cardRect: CGRect {
        let full = headRect(for: isDocked ? .hover : .full)
        let width: CGFloat = 300
        let preferredX = full.midX >= size.width / 2 ? full.minX - 9 - width : full.maxX + 9
        let x = min(max(preferredX, 2), size.width - width - 2)
        let y = min(max(full.minY, 2), size.height - 330 - 2)
        return CGRect(x: x, y: y, width: width, height: 330)
    }

    func bubbleRect(for pose: HeadPose) -> CGRect {
        let head = headRect(for: pose)
        let complete = mood == .complete
        let width: CGFloat = complete ? 34 : (mood == .attention && badgeNumber >= 10 ? 32 : 23)
        // The face is 63 drawing units from the full sprite's left edge.
        let faceOffset = roaming ? head.width * 0.26 : 63 * HeadPose.headWidth / 118 * scale
        let faceX = pose == .full ? (walkMirrored ? head.maxX - faceOffset : head.minX + faceOffset) : head.midX
        let x = min(max(faceX - width / 2, 1), size.width - width - 1)
        let height: CGFloat = complete ? 31 : 20
        let y = pose == .full && roaming && badgeBelow ? head.minY - height - 1 : head.maxY + 1
        return CGRect(x: x, y: y, width: width, height: height)
    }
    var badgeRect: CGRect { bubbleRect(for: pose) }
    var statusLabel: String {
        if !taskStatusEnabled { return napFrame > 0 ? "正在打盹" : coat.title + "桌宠" }
        switch mood {
        case .idle: return taskSource.title + " 空闲"
        case .working: return taskSource.title + " 正在忙"
        case .attention: return "有 \(badgeNumber) 个任务需要你"
        case .complete: return "任务完成，等你查看"
        case .disconnected: return "等待连接 " + taskSource.title
        }
    }
    func updateFaceHover(_ inside: Bool) {
        guard pointerOnFace != inside else { return }
        pointerOnFace = inside
        guard inside, napFrame == 0 else { return }
        petBlink()
    }
    private func petBlink() {
        guard headPatStartedAt == nil, !reduceMotion, !isNapping, napFrame == 0, blink == nil else { return }
        awakeBlinkSchedule = AwakeBlinkSchedule()
        blinkTask?.cancel()
        let clock = ContinuousClock()
        let current = HoverBlink(start: clock.now)
        blink = current
        blinkTask = Task { @MainActor [weak self] in
            do { try await clock.sleep(until: current.end) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.blink = nil
            self?.blinkTask = nil
        }
    }

    func updateGaze(at point: CGPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard headPatStartedAt == nil, isOnDesktop, !roaming, !dragging, napFrame == 0 else { return }
        let target = PetGaze.direction(to: point, in: petRect, mirrored: edge == .left)
        let elapsed = lastGazeSample.map { time - $0 } ?? 0.05
        lastGazeSample = time
        let next = reduceMotion ? target : gaze.approaching(target, elapsed: elapsed)
        if next != gaze { gaze = next }
    }

    func centerGaze() {
        lastGazeSample = nil
        if gaze != .center { gaze = .center }
    }

    func advanceAwakeBlink(at now: TimeInterval, visible: Bool,
                          delay: () -> TimeInterval = { .random(in: 3...8) }) {
        guard visible, !reduceMotion, !isNapping, napFrame == 0 else { stopBlink(); return }
        let eligible = isOnDesktop && !dragging && ledgeFrame == nil && rimBlend == nil && blink == nil
        if awakeBlinkSchedule.shouldStart(at: now, eligible: eligible, delay: delay) { petBlink() }
    }

    func stopBlink() {
        awakeBlinkSchedule = AwakeBlinkSchedule()
        blinkTask?.cancel()
        blinkTask = nil
        if blink != nil { blink = nil }
    }

    func hover(_ value: Bool) {
        guard isDocked else { return }
        hideTask?.cancel()
        if value { hovering = true }
        else {
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(300))
            hideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(until: deadline, clock: .continuous)
                guard !Task.isCancelled else { return }
                self?.hovering = false
            }
        }
    }
    var faceAction: String {
        switch presentation {
        case .docked, .dockedTasks: return "停在桌面"
        case .desktop: return napFrame > 0 ? "叫醒柴犬" : (taskStatusEnabled ? "查看任务" : "摸摸柴犬")
        case .tasks: return "收起任务卡片"
        }
    }

    func tap() {
        let wasAsleep = napFrame > 0 || napRequested
        touchPet()
        if wasAsleep { return }
        switch presentation {
        case .docked, .dockedTasks: stayOnDesktop()
        case .desktop: if taskStatusEnabled { openTasks() } else { petBlink() }
        case .tasks: closeTasks()
        }
    }

    func stayOnDesktop() {
        guard isDocked else { return }
        let previousPose = pose
        becomeDesktopPet()
        window?.leaveEdge(from: previousPose)
    }

    func toggleRoaming() {
        touchPet()
        let wasDocked = isDocked
        let previousPose = pose
        let previousRect = petRect
        if roaming {
            roaming = false
            walkFrame = nil
            window?.resizePet(from: previousRect)
        } else {
            becomeDesktopPet()
            centerGaze()
            updateFaceHover(false)
            stopBlink()
            roaming = true
            walkFacesRight = edge == .left
            preferences?.set(walkFacesRight, forKey: "petRoamingHeadingRight")
            if wasDocked { window?.leaveEdge(from: previousPose) }
            else { window?.resizePet(from: previousRect) }
        }
        preferences?.set(roaming, forKey: "petRoaming")
        window?.resetWalk()
    }

    func restFromRoaming() {
        guard roaming else { return }
        let previous = petRect
        let needsGround = ledgeFrame != nil || rimBlend != nil || walkInverted || window?.roamingNeedsGround == true
        becomeDesktopPet()
        // Clear every climbing representation even when no native window is attached.
        displayWalk(frame: nil, facingRight: walkFacesRight)
        placeBadge(below: false)
        centerGaze()
        window?.settleForRest(from: previous, onGround: needsGround)
    }

    func displayWalk(frame: Int?, facingRight: Bool, ledge: Int? = nil, blend: RimBlend? = nil, inverted: Bool = false) {
        if walkInverted != inverted { walkInverted = inverted }
        if rimBlend != blend { rimBlend = blend }
        if ledgeFrame != ledge { ledgeFrame = ledge }
        if walkFrame != frame { walkFrame = frame }
        if walkFacesRight != facingRight { walkFacesRight = facingRight }
    }

    private func endRoaming() {
        guard roaming else { return }
        roaming = false
        walkFrame = nil
        preferences?.set(false, forKey: "petRoaming")
        window?.resetWalk()
    }

    func becomeDesktopPet() {
        touchPet()
        endRoaming()
        hideTask?.cancel()
        hovering = false
        presentation = .desktop
        preferences?.set(true, forKey: "staysOnDesktop")
    }

    func openTasks() {
        guard taskStatusEnabled else { return }
        touchPet()
        stayOnDesktop()
        if !showPanel { completionsInOpenCard = [] }
        presentation = .tasks
        acknowledgeOpenCardIfVisible()
    }

    func openDockedTaskCard() {
        guard taskStatusEnabled, presentation == .docked else { return }
        completionsInOpenCard = []
        presentation = .dockedTasks
        acknowledgeOpenCardIfVisible()
    }

    func acknowledgeOpenCardIfVisible() {
        guard showPanel, window?.isVisible != false, rememberVisibleCompletions() else { return }
        completionInbox.save(to: preferences, source: taskSource)
        threads = completionInbox.rows(with: liveThreads)
    }

    func closeTasks() {
        switch presentation {
        case .dockedTasks: presentation = .docked
        case .tasks: presentation = .desktop
        default: break
        }
        completionsInOpenCard = []
    }

    func toggleTaskCard() {
        if showPanel { closeTasks() } else { openTasks() }
    }

    var savedDesktopPosition: CGPoint? {
        guard let point = preferences?.dictionary(forKey: "desktopPosition"),
              let x = point["x"] as? Double, let y = point["y"] as? Double,
              x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: x, y: y)
    }

    func saveDesktopPosition(_ point: CGPoint) {
        preferences?.set(["x": Double(point.x), "y": Double(point.y)], forKey: "desktopPosition")
    }

    func dock(_ side: Edge? = nil, on screen: NSScreen? = nil) {
        touchPet()
        endRoaming()
        centerGaze()
        if let side { edge = side }
        hideTask?.cancel()
        presentation = .docked
        desktopLocalOrigin = nil
        hovering = false
        preferences?.set(false, forKey: "staysOnDesktop")
        preferences?.set(edge.rawValue, forKey: "edge")
        window?.placeAtEdge(on: screen)
    }
    func openThread(_ thread: CodexThreadActivity) {
        guard demo == nil, let url = taskSource.sessionURL(thread.id) else { return }
        if taskSource == .copilot {
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.github.githubapp") else { return }
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }
    func demonstrate(_ mood: PetMood?) {
        demo = mood
    }
    var displayThreads: [CodexThreadActivity] {
        if let mood = demo {
            if mood == .idle || mood == .disconnected { return [] }
            return [CodexThreadActivity(
                id: "00000000-0000-0000-0000-000000000001", title: "示例任务 · 仅预览",
                cwd: nil,
                status: mood == .attention ? .awaitingFeedback : (mood == .complete ? .awaitingReview : .running),
                work: nil, turnStartedAt: Date(), turnCompletedAt: nil, updatedAt: nil
            )]
        }
        guard showPanel, !completionsInOpenCard.isEmpty else { return threads }
        let pendingIDs = Set(threads.filter { $0.status == .awaitingReview }.map(\.id))
        return threads.filter { $0.status.requiresAttention } + threads.filter { $0.status == .awaitingReview }
            + completionsInOpenCard.filter { !pendingIDs.contains($0.id) }
            + threads.filter { !$0.status.requiresAttention && $0.status != .awaitingReview }
    }
}
