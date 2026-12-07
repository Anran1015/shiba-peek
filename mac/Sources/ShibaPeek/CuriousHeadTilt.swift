import Foundation
import CoreGraphics

/// Samples in 330 × 189 portrait coordinates. nil means the pointer is off the painted dog.
struct CuriousHeadTilt {
    static let neck = CGPoint(x: 76, y: 132)
    private static let lean: TimeInterval = 0.48
    private static let hold: TimeInterval = 2
    private static let straighten: TimeInterval = 0.35
    static let duration: TimeInterval = lean + hold + straighten
    private var anchor: CGPoint?
    private var previousStroke: CGVector?
    private var strokeTime: TimeInterval = 0
    private var lastMovement: TimeInterval = 0
    private var lastSample: TimeInterval?
    private var motionAnchor: CGPoint?
    private var started: TimeInterval?
    private var latched = false

    mutating func sample(_ point: CGPoint?, at now: TimeInterval) -> CGFloat {
        if let lastSample, now < lastSample || now - lastSample > 1 { self = Self() }
        lastSample = now
        if let start = started, now - start >= Self.duration { started = nil }
        if let point {
            if now - lastMovement > 0.55 {
                previousStroke = nil
                anchor = motionAnchor
                if now - lastMovement >= 0.75 { latched = false }
            }
            if let last = motionAnchor, hypot(point.x-last.x, point.y-last.y) >= 1.5 {
                lastMovement = now; motionAnchor = point
            } else if motionAnchor == nil {
                motionAnchor = point; lastMovement = now
            }
            if started != nil || latched {
                anchor = point; previousStroke = nil
            } else if let origin = anchor {
                let dx = point.x-origin.x, dy = point.y-origin.y, length = hypot(dx,dy)
                if length >= 8 {
                    let unit = CGVector(dx:dx/length, dy:dy/length)
                    if !latched, started == nil, let prior = previousStroke, now-strokeTime <= 0.55,
                       prior.dx*unit.dx + prior.dy*unit.dy <= -0.423 {
                        latched = true; started = now
                    }
                    anchor = point; previousStroke = unit; strokeTime = now
                }
            } else { anchor = point }
        } else {
            anchor = nil; previousStroke = nil; motionAnchor = nil; latched = false
        }
        guard let start = started else { return 0 }
        let elapsed = now-start
        func ease(_ t: Double) -> Double { (1-cos(.pi*min(1,max(0,t))))/2 }
        if elapsed < Self.lean { return 14*ease(elapsed/Self.lean) }
        let returning = elapsed - (Self.lean + Self.hold)
        if returning <= 0 { return 14 }
        return 14*(1-ease(returning/Self.straighten))
    }

    /// Convert a point on the tilted head back to the registered open-eye artwork.
    static func untilted(_ point: CGPoint, angle: CGFloat) -> CGPoint {
        let r = -angle * .pi/180, x = point.x-neck.x, y = point.y-neck.y
        return CGPoint(x:neck.x+x*cos(r)-y*sin(r), y:neck.y+x*sin(r)+y*cos(r))
    }
}
