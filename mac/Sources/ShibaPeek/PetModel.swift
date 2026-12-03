import AppKit
import Combine
import SwiftUI

enum PetMood: String, CaseIterable {
    case idle, working, attention, complete, disconnected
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

@MainActor
final class PetModel: ObservableObject {
    @Published var threads: [CodexThreadActivity] = []
    @Published var connected = false
    @Published var connectionText = "连接 Codex…"
    @Published var attentionAvailable = false
    enum Presentation { case docked, desktop, tasks }
    @Published private(set) var presentation: Presentation
    var isOnDesktop: Bool { presentation != .docked }
    var showPanel: Bool { presentation == .tasks }
    @Published var desktopLocalOrigin: CGPoint?
    @Published var hovering = false
    @Published private(set) var blink: HoverBlink?
    @Published private(set) var gaze: PetGaze = .center
    private var lastGazeSample: TimeInterval?
    private(set) var pointerOnFace = false
    @Published var edge: Edge = .right
    @Published private(set) var coat: PetCoat
    @Published private(set) var scale: CGFloat
    static let scaleRange: ClosedRange<CGFloat> = 1.25...2.50
    static let defaultScale: CGFloat = 1.5
    @Published var demo: PetMood?
    @Published var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        didSet { if reduceMotion { stopBlink() } }
    }
    weak var window: PetWindow?
    let preferences: UserDefaults?
    private var hideTask: Task<Void, Never>?
    private var blinkTask: Task<Void, Never>?
    private var motionSubscription: AnyCancellable?

    enum Edge: String { case left, right }
    // Room for the 250% full-body sprite beside the 300-point task card.
    let size = CGSize(width: 600, height: 360)
    var dragging = false

    init(client: CodexDesktopIPCClient? = nil, preferences: UserDefaults? = .standard) {
        self.preferences = preferences
        self.coat = PetCoat(rawValue: preferences?.string(forKey: "petCoat") ?? "") ?? .black
        let savedScale = preferences?.object(forKey: "petScale") as? Double ?? Self.defaultScale
        self.scale = Self.boundedScale(savedScale)
        self.presentation = preferences?.bool(forKey: "staysOnDesktop") == true ? .desktop : .docked
        if let saved = preferences?.string(forKey: "edge"), let e = Edge(rawValue: saved) { edge = e }
        client?.$activeThreads.assign(to: &$threads)
        client?.$isConnected.assign(to: &$connected)
        client?.$status.assign(to: &$connectionText)
        client?.$attentionAvailable.assign(to: &$attentionAvailable)
        motionSubscription = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .map { _ in NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
            .removeDuplicates().sink { [weak self] enabled in self?.reduceMotion = enabled }
    }

    var attentionCount: Int { threads.filter { $0.status.requiresAttention }.count }
    var completedCount: Int { threads.filter { $0.status == .awaitingReview }.count }
    var runningCount: Int { threads.filter { $0.status == .running }.count }
    var mood: PetMood {
        if let demo { return demo }
        if !connected { return .disconnected }
        if attentionCount > 0 { return .attention }
        if completedCount > 0 { return .complete }
        if runningCount > 0 { return .working }
        return .idle
    }
    var badgeNumber: Int { demo == .attention ? 3 : attentionCount }
    /// Geometry is adapted from DIY AI Desktop Pet's edge docking and hit-testing.
    /// Keep the window inside a single screen; clip only the pet, avoiding bleed onto another display.
    var pose: HeadPose { isOnDesktop ? .full : (hovering ? .hover : .rest) }
    var petRect: CGRect { headRect(for: pose) }

    func selectCoat(_ value: PetCoat) {
        coat = value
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
        preferences?.set(Double(next), forKey: "petScale")
    }

    func petSize(for pose: HeadPose) -> CGSize {
        CGSize(width: pose.size.width * scale, height: pose.size.height * scale)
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

    var cardRect: CGRect {
        let full = headRect(for: .full)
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
        let faceOffset = 63 * HeadPose.headWidth / 118 * scale
        let faceX = pose == .full ? (edge == .left ? head.maxX - faceOffset : head.minX + faceOffset) : head.midX
        let x = min(max(faceX - width / 2, 1), size.width - width - 1)
        return CGRect(x: x, y: head.maxY + 1, width: width, height: complete ? 31 : 20)
    }
    var badgeRect: CGRect { bubbleRect(for: pose) }
    var statusLabel: String {
        switch mood {
        case .idle: return "Codex 空闲"
        case .working: return "Codex 正在忙"
        case .attention: return "有 \(badgeNumber) 个任务需要你"
        case .complete: return "任务完成，等你查看"
        case .disconnected: return "等待连接 Codex"
        }
    }
    func updateFaceHover(_ inside: Bool) {
        guard pointerOnFace != inside else { return }
        pointerOnFace = inside
        guard inside, !reduceMotion else { return }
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
        guard isOnDesktop, !dragging else { return }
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

    private func stopBlink() {
        blinkTask?.cancel()
        blinkTask = nil
        if blink != nil { blink = nil }
    }

    func hover(_ value: Bool) {
        guard presentation == .docked else { return }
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
        case .docked: return "停在桌面"
        case .desktop: return "查看任务"
        case .tasks: return "收起任务卡片"
        }
    }

    func tap() {
        switch presentation {
        case .docked: stayOnDesktop()
        case .desktop: openTasks()
        case .tasks: closeTasks()
        }
    }

    func stayOnDesktop() {
        guard presentation == .docked else { return }
        let previousPose = pose
        becomeDesktopPet()
        window?.leaveEdge(from: previousPose)
    }

    func becomeDesktopPet() {
        hideTask?.cancel()
        hovering = false
        presentation = .desktop
        preferences?.set(true, forKey: "staysOnDesktop")
    }

    func openTasks() {
        stayOnDesktop()
        presentation = .tasks
    }

    func closeTasks() {
        if presentation == .tasks { presentation = .desktop }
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

    func dock(_ side: Edge? = nil) {
        centerGaze()
        if let side { edge = side }
        hideTask?.cancel()
        presentation = .docked
        desktopLocalOrigin = nil
        hovering = false
        preferences?.set(false, forKey: "staysOnDesktop")
        preferences?.set(edge.rawValue, forKey: "edge")
        window?.placeAtEdge()
    }
    func openThread(_ thread: CodexThreadActivity) {
        guard UUID(uuidString: thread.id) != nil,
              let url = URL(string: "codex://threads/" + thread.id) else { return }
        NSWorkspace.shared.open(url)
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
        return threads
    }
}
