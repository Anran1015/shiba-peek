import Foundation

/// Position is the lower-left screen origin of the sprite. A horizontal leg never
/// changes the feet's Y. The caller decides what surface connects at its end.
struct DesktopWalk {
    private var gait: CGFloat = 0
    private(set) var facingRight: Bool
    private(set) var frame: Int?
    private(set) var reachedEdge = false

    init(facingRight: Bool = false) { self.facingRight = facingRight }

    mutating func face(right: Bool) { facingRight = right; reachedEdge = false }

    mutating func advance(from point: CGPoint, in limits: CGRect, scale: CGFloat, elapsed: TimeInterval) -> CGPoint {
        guard limits.width > 0, scale > 0, elapsed.isFinite, elapsed > 0 else { return point }
        let unit = scale * PetArtworkScale.walkMotionUnit
        let step = 24 * unit * min(elapsed, 0.065) * (facingRight ? 1 : -1)
        let x = min(max(point.x + step, limits.minX), limits.maxX)
        gait += abs(x - point.x) / unit
        frame = Int(gait / 11.83 * 24) % 24
        reachedEdge = facingRight ? x >= limits.maxX : x <= limits.minX
        return CGPoint(x: x, y: point.y)
    }
}
