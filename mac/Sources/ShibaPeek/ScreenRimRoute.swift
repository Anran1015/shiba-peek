import AppKit

struct RimBlend: Equatable {
    let wallRight: Bool
    let walkRight: Bool
    let ceiling: Bool
    let walkOffsetPixels: Int
    let step: Int // 0 is walking; 8 is gripping the wall.
}

/// The screen boundary is approached from the inside. Unlike an app window,
/// there is no drawable space above this surface. Bend around its inner corners
/// and reserve the status bubble's headroom along the whole upper horizontal leg.
@MainActor struct ScreenRimRoute {
    enum Section { case horizontal, entering, vertical, leaving }
    private(set) var section: Section = .horizontal
    private(set) var onTop = false
    private(set) var rightWall = false
    private var up = true
    private var progress: CGFloat = 0
    private var footY: CGFloat = 0
    private var startY: CGFloat = 0
    private var gait: CGFloat = 0

    struct Sample {
        var rect: CGRect
        var mirrored: Bool
        var inverted = false
        var wallFrame: Int?
        var blend: RimBlend?
    }

    static let walkingSize = PetArtworkScale.walkingSize(width: 328, height: 314)
    static var wallSize: CGSize {
        let size = LedgeArt.bounds[105].size
        return CGSize(width: size.width * LedgeArt.pixelToPoints, height: size.height * LedgeArt.pixelToPoints)
    }
    static var blendSize: CGSize {
        // The composite canvas uses the walking PNG density at every corner.
        let unit = PetArtworkScale.walkPointPerPixel
        return CGSize(width: ceil(max(walkingSize.width,wallSize.width)/unit) * unit,
                      height: ceil(max(walkingSize.height,wallSize.height)/unit) * unit)
    }

    mutating func start(at foot: CGFloat, right: Bool, area: CGRect, scale: CGFloat) -> Bool {
        let size = Self.blendSize
        guard area.width >= (size.width + 10)*scale && area.height >= (size.height + 12)*scale else { return false }
        rightWall = right; up = !onTop; section = .entering
        startY = foot; footY = foot; progress = 0; gait = 0
        return true
    }

    mutating func advance(area: CGRect, scale: CGFloat, elapsed: TimeInterval) -> Sample {
        let dt = min(max(elapsed,0),0.065)
        let wall = Self.wallSize, walk = Self.walkingSize, canvas = Self.blendSize
        let wallTop = area.maxY - wall.height * scale
        let walkTop = area.maxY - walk.height * scale
        func aligned(_ size: CGSize, y: CGFloat, inward: CGFloat = 0) -> CGRect {
            let width = size.width*scale
            return CGRect(x: rightWall ? area.maxX-width-inward : area.minX+inward,
                          y: y, width: width, height: size.height*scale)
        }
        if section == .vertical {
            let destination = up ? wallTop : area.minY
            let motionUnit = PetArtworkScale.ledgeMotionUnit * scale
            let delta = min(abs(destination-footY),24*motionUnit*dt)
            footY += (up ? 1 : -1)*delta
            gait += delta/motionUnit
            let step = Int(floor(gait/20*24)) % 24
            let index = 105 + (up ? step : (24-step)%24)
            if abs(footY-destination)<0.001 {
                section = .leaving; startY = destination; progress = 0
            }
            return Sample(rect: aligned(wall,y:footY),mirrored:rightWall,wallFrame:index,blend:nil)
        }
        let entering = section == .entering
        progress = min(1,progress+dt/0.32)
        let t = progress*progress*(3-2*progress)
        let walkRight = entering ? rightWall : !rightWall
        let towardWall = entering ? t : 1-t
        let endY: CGFloat
        if entering { endY = min(max(startY + (up ? 6 : -6)*PetArtworkScale.ledgeMotionUnit*scale, area.minY),wallTop) }
        else { endY = up ? walkTop : area.minY }
        footY = startY+(endY-startY)*t
        let inward = entering ? 0 : t*6*PetArtworkScale.walkMotionUnit*scale
        if progress >= 1 {
            if entering {
                section = .vertical
                return Sample(rect: aligned(wall,y:footY),mirrored:rightWall,wallFrame:105,blend:nil)
            }
            section = .horizontal; onTop = up
            return Sample(rect: aligned(walk,y:footY,inward:inward),mirrored:walkRight,inverted:onTop,wallFrame:nil,blend:nil)
        }
        // The blend has the tall wall canvas so every scan-line stays in the safe
        // area. When leaving the upper corner, align artwork to the changing foot
        // line inside that canvas rather than clipping the taller fading sprite.
        let blendRect = aligned(canvas,y:min(footY,area.maxY-canvas.height*scale),inward:inward)
        let blend = RimBlend(wallRight: rightWall, walkRight: walkRight, ceiling: entering ? onTop : up,
                             walkOffsetPixels: Int(((footY-blendRect.minY)/(scale*PetArtworkScale.walkPointPerPixel)).rounded()), step: Int((towardWall*8).rounded()))
        return Sample(rect: blendRect,mirrored:false,wallFrame:nil,blend:blend)
    }
}

@MainActor enum ScreenRimArtwork {
    private static var last: (PetCoat,RimBlend,Int,NSBitmapImageRep)?
    static func sprite(coat: PetCoat, blend: RimBlend, twist: Int = 0) -> NSBitmapImageRep {
        if let (c,b,t,bmp) = last, c == coat && b == blend && t == twist { return bmp }
        let size = ScreenRimRoute.blendSize
        let unit = PetArtworkScale.walkPointPerPixel
        let w = Int((size.width/unit).rounded()), h = Int((size.height/unit).rounded())
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setBlendMode(.plusLighter)
        let fraction = CGFloat(blend.step)/8
        func draw(_ image: CGImage, size: CGSize, mirrored: Bool, opacity: CGFloat, offsetY: Int = 0, inverted: Bool = false) {
            let width=size.width/unit, height=size.height/unit
            ctx.saveGState(); ctx.setAlpha(opacity)
            let x = blend.wallRight ? CGFloat(w)-width : 0
            // Near the top, both silhouettes share their crown line so the feet
            // can round the inside corner as the standing body straightens.
            ctx.translateBy(x: x+(mirrored ? width : 0), y: CGFloat(offsetY)+(inverted ? height : 0))
            ctx.scaleBy(x: mirrored ? -1 : 1,y: inverted ? -1 : 1)
            ctx.draw(image,in:CGRect(x:0,y:0,width:width,height:height)); ctx.restoreGState()
        }
        draw(AwakeTailArt.walking(coat,nil,twist:twist).cgImage!,size:ScreenRimRoute.walkingSize,mirrored:blend.walkRight,opacity:1-fraction,offsetY:blend.walkOffsetPixels,inverted:blend.ceiling)
        draw(AwakeTailArt.climbing(coat,105,twist:twist).cgImage!,size:ScreenRimRoute.wallSize,mirrored:blend.wallRight,opacity:fraction)
        let bmp = NSBitmapImageRep(cgImage:ctx.makeImage()!)
        last=(coat,blend,twist,bmp);return bmp
    }
}
