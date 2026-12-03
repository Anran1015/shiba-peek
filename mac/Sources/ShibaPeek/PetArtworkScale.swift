import Foundation

/// All artwork uses the docked head's point size at a stored user scale of one.
/// The 480px walking master spans a 240-unit SVG, whose head is 86 units wide.
/// On a 397px ledge tile, the same neutral head uses its 894px / 5 SVG outline at
/// a .475 transform; yaw and pitch account for the small projected variation.
enum PetArtworkScale {
    static let headWidth: CGFloat = 44.8
    static let walkHeadPixels: CGFloat = 172
    static let ledgeHeadPixels: CGFloat = 894.0 / 5 * 0.475
    static let walkPointPerPixel = headWidth / walkHeadPixels
    static let ledgePointPerPixel = headWidth / ledgeHeadPixels
    // Route and stride lengths from the original rig use 3 walk pixels or 1.5 ledge pixels per unit.
    static let walkMotionUnit = 3 * walkPointPerPixel
    static let ledgeMotionUnit = 1.5 * ledgePointPerPixel

    static func walkingSize(width: Int, height: Int) -> CGSize {
        CGSize(width: CGFloat(width) * walkPointPerPixel, height: CGFloat(height) * walkPointPerPixel)
    }
}
