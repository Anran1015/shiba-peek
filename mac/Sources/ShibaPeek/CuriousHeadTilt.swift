import Foundation
import CoreGraphics

/// Samples in 330 × 189 portrait coordinates. nil means the pointer is off the painted dog.
struct CuriousHeadTilt {
    static let neck = CGPoint(x: 76, y: 132)
    private static let lean: TimeInterval = 0.48
    private static let hold: TimeInterval = 2
    private static let straighten: TimeInterval = 0.35
    static let duration: TimeInterval = lean + hold + straighten
    private static let minStroke: CGFloat = 5
    private static let reversalCosine = cos(105.0 * Double.pi / 180)
    private var origin: CGPoint?
    private var previous: CGPoint?
    private var axis: CGVector?
    private var peak = CGPoint.zero
    private var peakAt: TimeInterval = 0
    private var lastMovement: TimeInterval = 0
    private var lastSample: TimeInterval?
    private var gapSince: TimeInterval?
    private(set) var started: TimeInterval?
    private var latched = false

    private mutating func leave() {
        origin = nil; previous = nil; axis = nil; gapSince = nil; latched = false
    }

    mutating func sample(_ point: CGPoint?, at now: TimeInterval, nearDog: Bool = false) -> CGFloat {
        if let lastSample {
            // A timer may already have sampled a newer position than a queued mouse event.
            if now < lastSample { return angle(at: lastSample) }
            if now - lastSample > 1 { leave() }
        }
        lastSample = now
        if let start = started, now-start >= Self.duration { started = nil }
        if let point {
            if let gapSince, let previous {
                let dx = point.x-previous.x, dy = point.y-previous.y
                if now-gapSince > 0.1 || hypot(dx,dy) > 22 { leave() }
                else {
                    // Skip the unsampled displacement across a small notch in the silhouette.
                    origin = origin.map { CGPoint(x:$0.x+dx,y:$0.y+dy) }
                    peak = CGPoint(x:peak.x+dx,y:peak.y+dy)
                    self.previous = point
                }
            }
            gapSince = nil
            observe(point, at: now)
        } else if nearDog, previous != nil {
            if gapSince == nil { gapSince = now }
            if let gapSince, now-gapSince > 0.1 { leave() }
        } else { leave() }
        return angle(at: now)
    }

    private mutating func observe(_ point: CGPoint, at now: TimeInterval) {
        guard let last = previous else {
            previous = point; origin = point; lastMovement = now; return
        }
        guard hypot(point.x-last.x,point.y-last.y) >= 1 else { return }
        let pause = now-lastMovement
        if pause > 0.7 || (latched && pause >= 0.35) { origin = last; axis = nil; latched = false }
        previous = point; lastMovement = now
        guard started == nil, !latched else { origin = point; axis = nil; return }
        if let axis {
            let rx = point.x-peak.x, ry = point.y-peak.y
            let projection = rx*axis.dx + ry*axis.dy
            // Keep the true farthest sample even if it is only a fraction of a stroke
            // past the original threshold. The return is measured from that peak.
            if projection > 0 { peak = point; peakAt = now; return }
            let distance = hypot(rx,ry)
            if distance < Self.minStroke { return }
            if now-peakAt <= 0.7 && projection <= Self.reversalCosine * distance {
                started = now; latched = true; self.axis = nil; return
            }
            origin = peak; self.axis = nil
        }
        guard let origin else { return }
        let dx = point.x-origin.x, dy = point.y-origin.y, distance = hypot(dx,dy)
        if distance >= Self.minStroke {
            axis = CGVector(dx:dx/distance,dy:dy/distance); peak = point; peakAt = now
        }
    }

    private func angle(at now: TimeInterval) -> CGFloat {
        guard let start = started else { return 0 }
        let elapsed = now-start
        func ease(_ t: Double) -> Double { (1-cos(.pi*min(1,max(0,t))))/2 }
        if elapsed < Self.lean { return 14*ease(elapsed/Self.lean) }
        let returning = elapsed-(Self.lean+Self.hold)
        if returning <= 0 { return 14 }
        return 14*(1-ease(returning/Self.straighten))
    }

    /// Convert a point on the tilted head back to the registered open-eye artwork.
    static func untilted(_ point: CGPoint, angle: CGFloat) -> CGPoint {
        let r = -angle * .pi/180, x = point.x-neck.x, y = point.y-neck.y
        return CGPoint(x:neck.x+x*cos(r)-y*sin(r), y:neck.y+x*sin(r)+y*cos(r))
    }
}
