import Foundation

/// A quiet spell gets one opportunity to play before the desktop pet's three-minute nap.
struct SoloIdleClock {
    private let playDelay: () -> TimeInterval?
    private var deadline: TimeInterval?
    private var willPlay = false
    private var owesRest = false

    init(playDelay: @escaping () -> TimeInterval? = { Bool.random() ? .random(in: 120...165) : nil }) {
        self.playDelay = playDelay
    }

    mutating func interrupt() { deadline = nil }

    mutating func restAfterPlay() {
        interrupt()
        owesRest = true
    }

    mutating func advance(at now: TimeInterval, eligible: Bool, sleeping: Bool) -> Bool {
        if sleeping { owesRest = false }
        guard eligible, !sleeping else { interrupt(); return false }
        guard let deadline else {
            let delay = owesRest ? nil : playDelay()
            willPlay = delay != nil
            self.deadline = now + (delay ?? 180)
            return false
        }
        guard now >= deadline else { return false }
        interrupt()
        owesRest = false
        return willPlay
    }
}
