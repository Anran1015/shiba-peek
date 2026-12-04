import AppKit

struct TailMotion: Equatable {
    var atlasFrame = 0
    var twist = 0
    static let still = TailMotion()
}

/// Separate little bursts separated by fresh, irregular pauses. All consumers
/// sample the same pose, including native hit-testing. Time is monotonic seconds.
struct AwakeTail {
    static let bursts = [0...40, 45...98, 102...144]
    // Tail-root rotation in degrees, sampled from render_wag.angle_at at 25 fps.
    static let angles: [Int] = [
        0, -2, -3, 2, 8, 13, 14, 10, 3, -5, -11, -11, -6, 1, 9, 14,
        16, 14, 8, 0, -6, -8, -5, -1, 3, 6, 6, 5, 3, 1, -1, -2,
        -1, -1, 0, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, -1,
        -4, -6, -6, 0, 7, 12, 12, 6, -4, -12, -14, -8, 1, 10, 16, 16,
        10, 2, -7, -11, -8, -2, 5, 10, 12, 11, 7, 2, -4, -7, -7, -5,
        -2, 1, 3, 4, 4, 2, 0, -1, -1, -1, 0, 0, 1, 1, 1, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 3, 6, 8, 7, 2, -5, -10, -12,
        -8, -2, 5, 11, 15, 15, 10, 4, -4, -9, -9, -7, -3, 2, 5, 7,
        7, 6, 4, 2, -1, -2, -3, -2, 0, 1, 1, 1, 1, 0, 0, 0,
        0,
    ]
    private var start: TimeInterval?
    private var choice = 0
    private var rate: Double = 33
    private var last: TimeInterval?

    mutating func sample(at now: TimeInterval, enabled: Bool, random: () -> Double = { .random(in: 0..<1) }) -> TailMotion {
        guard enabled && now.isFinite else { start = nil; last = nil; return .still }
        if let last, now < last || now-last > 2 { start = nil }
        last = now
        if let start {
            guard now >= start else { return .still }
            let burst = Self.bursts[choice]
            let frame = burst.lowerBound + Int((now-start)*rate)
            if frame <= burst.upperBound {
                let degrees = Self.angles[frame]
                let level = min(2, max(-2, Int((Double(degrees)/7.5).rounded())))
                return TailMotion(atlasFrame: frame, twist: level)
            }
        }
        start = now + 3 + 6*random()
        choice = min(2,Int(3*random()))
        rate = 29 + 10*random()
        return .still
    }
}

@MainActor enum AwakeTailArt {
    private struct Patch: Decodable {
        let local: CGRect
        let atlas: CGPoint
        init(from decoder: Decoder) throws {
            var v = try decoder.unkeyedContainer()
            local = try CGRect(x:v.decode(Int.self), y:v.decode(Int.self), width:v.decode(Int.self), height:v.decode(Int.self))
            atlas = try CGPoint(x:v.decode(Int.self), y:v.decode(Int.self))
        }
    }
    private static let patches: [Patch] = {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        guard let url = bundle.url(forResource:"tail-twitch",withExtension:"json",subdirectory:"Heads"),
              let data = try? Data(contentsOf:url), let rows = try? JSONDecoder().decode([Patch].self,from:data),
              rows.count == 154 else { preconditionFailure("Missing registered tail patches") }
        return rows
    }()
    private static var last: (PetCoat,Int,Int,NSBitmapImageRep)?

    static func walking(_ coat: PetCoat, _ frame: Int?, twist: Int) -> NSBitmapImageRep {
        adjusted(HeadArtwork.walkSprite(coat:coat,frame:frame), coat:coat, pose:frame.map { 1+$0 } ?? 0, twist:twist)
    }
    static func climbing(_ coat: PetCoat, _ frame: Int, twist: Int) -> NSBitmapImageRep {
        adjusted(LedgeArt.sprite(coat:coat,frame:frame), coat:coat, pose:25+frame, twist:twist)
    }
    private static func adjusted(_ base: NSBitmapImageRep, coat: PetCoat, pose: Int, twist: Int) -> NSBitmapImageRep {
        guard twist != 0 else { return base }
        if let (c,i,t,bmp)=last, c==coat && i==pose && t==twist { return bmp }
        let patch = patches[pose], variant = twist < 0 ? twist+2 : twist+1
        let sheet = HeadArtwork.image(coat.rawValue+"-tail-twitch").cgImage!
        let clip = CGRect(x:patch.atlas.x+CGFloat(variant)*patch.local.width,y:patch.atlas.y,width:patch.local.width,height:patch.local.height)
        let original = base.cgImage!, part = sheet.cropping(to:clip)!
        let ctx = CGContext(data:nil,width:original.width,height:original.height,bitsPerComponent:8,bytesPerRow:4*original.width,
                            space:original.colorSpace ?? CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .none
        ctx.setBlendMode(.copy)
        ctx.draw(original,in:CGRect(x:0,y:0,width:original.width,height:original.height))
        var dest = patch.local; dest.origin.y = CGFloat(original.height) - dest.maxY
        ctx.draw(part,in:dest)
        let result=NSBitmapImageRep(cgImage:ctx.makeImage()!); last=(coat,pose,twist,result); return result
    }
}
