import AppKit
import SwiftUI

enum PetCoat: String, CaseIterable {
    case black, golden, sesame, white

    static var menuTitle: String { L10n.text("毛色", "Coat") }

    var title: String {
        switch self {
        case .black: return L10n.text("黑柴", "Black")
        case .golden: return L10n.text("赤柴", "Red")
        case .sesame: return L10n.text("胡麻柴", "Sesame")
        case .white: return L10n.text("白柴", "White")
        }
    }
    var assetPrefix: String { self == .black ? "" : rawValue + "-" }
}

/// A binocular direction in unmirrored artwork coordinates (Y increases downward).
struct PetGaze: Equatable {
    var x: CGFloat = 0
    var y: CGFloat = 0
    static let center = PetGaze()

    static func direction(to point: CGPoint, in rect: CGRect, mirrored: Bool) -> PetGaze {
        guard rect.width > 0 else { return .center }
        let eyeX = mirrored ? rect.maxX - rect.width * 0.21474 : rect.minX + rect.width * 0.21474
        let eyeY = rect.maxY - rect.height * 0.45695
        let dx = (point.x - eyeX) * (mirrored ? -1 : 1)
        let dy = eyeY - point.y
        let distance = hypot(hypot(dx, dy), rect.width * 0.17)
        return PetGaze(x: dx / distance, y: dy / distance)
    }

    /// Keep close tracking responsive while softening the extreme glance, especially vertically.
    var pupilOffset: PetGaze {
        let radius = hypot(x, y)
        guard radius > 0 else { return .center }
        func gain(_ strength: CGFloat) -> CGFloat {
            let distance = radius * strength
            return tanh(distance) / distance
        }
        return PetGaze(x: x * gain(2.18), y: y * gain(3))
    }

    func approaching(_ target: PetGaze, elapsed: TimeInterval) -> PetGaze {
        let fraction = 1 - exp(-max(0,elapsed)/0.052)
        let value = PetGaze(x: x+(target.x-x)*fraction, y: y+(target.y-y)*fraction)
        return hypot(value.x-target.x, value.y-target.y) < 0.001 ? target : value
    }
}

@MainActor
enum HeadPose: String, CaseIterable {
    case rest, hover, full

    static let headWidth = PetArtworkScale.headWidth

    func size(for coat: PetCoat) -> CGSize {
        let bitmap = HeadArtwork.sprite(for: self, coat: coat)
        let width = self == .full ? CGFloat(bitmap.pixelsWide) / 3 : Self.headWidth
        return CGSize(width: width, height: width * CGFloat(bitmap.pixelsHigh) / CGFloat(bitmap.pixelsWide))
    }

    func exposedWidth(for coat: PetCoat) -> CGFloat {
        switch self {
        case .rest: return 24
        case .hover: return 34.4
        case .full: return size(for: coat).width
        }
    }
}

/// The view and the transparent panel's pixel hit test sample the same animation clock and artwork.
@MainActor
enum HeadArtwork {
    static let fps = 25.0
    private static let columns = 12
    private static let frameCount = 145
    private static var images: [String: NSBitmapImageRep] = [:]
    private static var lastFrame: (coat: PetCoat, index: Int, bitmap: NSBitmapImageRep)?
    private static var gazeFrames: [PetCoat:[Int:GazeLayers]] = [:]

    struct GazeLayers { let backing: CGImage; let pupils: CGImage; let aperture: CGImage }

    static func gazeLayers(for coat: PetCoat, phase: Int) -> GazeLayers {
        if let frame = gazeFrames[coat]?[phase] { return frame }
        let sheet = image(coat.assetPrefix + "full-gaze").cgImage!
        let w = sheet.width / 6, h = sheet.height / 3
        func cell(_ row: Int) -> CGImage { sheet.cropping(to: CGRect(x: phase*w, y: row*h, width: w, height: h))! }
        let frame = GazeLayers(backing: cell(0), pupils: cell(1), aperture: cell(2))
        gazeFrames[coat, default: [:]][phase] = frame
        return frame
    }

    static func walkSprite(coat: PetCoat, frame: Int?) -> NSBitmapImageRep {
        let pose = frame.map { String(format: "walk-%02d", $0) } ?? "stand"
        return image(coat.rawValue + "-" + pose)
    }

    static func image(_ name: String) -> NSBitmapImageRep {
        if let bitmap = images[name] { return bitmap }
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        let data: Data?
        if let url = bundle.url(forResource: name, withExtension: "png.lzma", subdirectory: "Heads") {
            data = NSData(contentsOf: url).flatMap { try? $0.decompressed(using: .lzma) as Data }
        } else {
            data = bundle.url(forResource: name, withExtension: "png", subdirectory: "Heads").flatMap { try? Data(contentsOf: $0) }
        }
        guard let data, let bitmap = NSBitmapImageRep(data: data), bitmap.cgImage != nil else {
            preconditionFailure("Could not load Shiba Peek artwork: " + name)
        }
        images[name] = bitmap
        return bitmap
    }

    static func sprite(for pose: HeadPose, coat: PetCoat, tailFrame: Int = 0) -> NSBitmapImageRep {
        let still = image(coat.assetPrefix + pose.rawValue)
        guard pose == .full, tailFrame > 0 else { return still }
        let index = min(frameCount-1,tailFrame)
        if let lastFrame, lastFrame.coat == coat, lastFrame.index == index { return lastFrame.bitmap }
        let sheet = image(coat.assetPrefix + "wag-atlas").cgImage!
        let rect = CGRect(x: index % columns * still.pixelsWide, y: index / columns * still.pixelsHigh,
                          width: still.pixelsWide, height: still.pixelsHigh)
        let bitmap = NSBitmapImageRep(cgImage: sheet.cropping(to: rect)!)
        lastFrame = (coat, index, bitmap)
        return bitmap
    }

    private static var napFrames: [String: NSBitmapImageRep] = [:]
    static func napSprite(coat: PetCoat, frame: Int, mirrored: Bool) -> NSBitmapImageRep {
        let name = coat.assetPrefix + (mirrored ? "full-nap-left" : "full-nap")
        let index = min(8, max(1, frame)) - 1
        let key = name + String(index)
        if let bitmap = napFrames[key] { return bitmap }
        let sheet = image(name).cgImage!
        let width = sheet.width / 4, height = sheet.height / 2
        let rect = CGRect(x: index % 4 * width, y: index / 4 * height, width: width, height: height)
        let bitmap = NSBitmapImageRep(cgImage: sheet.cropping(to: rect)!)
        napFrames[key] = bitmap
        return bitmap
    }

    static func eyelids(for pose: HeadPose, coat: PetCoat, phase: Int) -> CGImage {
        let sheet = image(coat.assetPrefix + pose.rawValue + "-blink").cgImage!
        let width = sheet.width / 5
        return sheet.cropping(to: CGRect(x: (phase - 1) * width, y: 0, width: width, height: sheet.height))!
    }

    // The fixed underlay covers the neck behind the tilting head. All wag-frame
    // differences begin at x=192; sample the animated body beyond this seam.
    static let curiousSeam: CGFloat = 181

    static func hitsCuriousPose(at point: CGPoint, coat: PetCoat, tailFrame: Int, angle: CGFloat, faceOnly: Bool) -> Bool {
        func painted(_ bitmap: NSBitmapImageRep, _ p: CGPoint) -> Bool {
            guard p.x >= 0, p.y >= 0, p.x < CGFloat(bitmap.pixelsWide), p.y < CGFloat(bitmap.pixelsHigh) else { return false }
            return (bitmap.colorAt(x:Int(p.x), y:Int(p.y))?.alphaComponent ?? 0) > 0.2
        }
        if painted(image(coat.assetPrefix + "curious-head"), CuriousHeadTilt.untilted(point, angle:angle)) { return true }
        if faceOnly { return false }
        return painted(point.x >= curiousSeam ? sprite(for:.full,coat:coat,tailFrame:tailFrame) : image(coat.assetPrefix + "curious-underlay"), point)
    }
}

struct ShibaArt: View {
    var pose: HeadPose = .full
    var coat: PetCoat
    var tailFrame = 0
    var icon = false
    var blink: HoverBlink?
    var gaze: PetGaze = .center
    var headTilt: CGFloat = 0

    var body: some View {
        if !icon && blink != nil {
            TimelineView(.animation(minimumInterval: 1 / 60)) { _ in
                artwork(eyelidPhase: blink?.phase(at: ContinuousClock().now) ?? 0)
            }
        } else {
            artwork(eyelidPhase: 0)
        }
    }

    @ViewBuilder func artwork(eyelidPhase: Int) -> some View {
        let base = icon ? HeadArtwork.image("icon-master") : HeadArtwork.sprite(for: pose, coat: coat, tailFrame: tailFrame)
        if headTilt != 0 && pose == .full && !icon {
            ZStack {
                picture(HeadArtwork.image(coat.assetPrefix + "curious-underlay").cgImage!)
                    .mask {
                        GeometryReader { area in
                            Rectangle().frame(width:tailFrame == 0 ? area.size.width : area.size.width*HeadArtwork.curiousSeam/330)
                        }
                    }
                if tailFrame != 0 {
                    picture(base.cgImage!).mask {
                        GeometryReader { area in
                            Rectangle().offset(x:area.size.width*HeadArtwork.curiousSeam/330)
                        }
                    }
                }
                picture(HeadArtwork.image(coat.assetPrefix + "curious-head").cgImage!)
                    .overlay { eyeLayer(eyelidPhase) }
                    .rotationEffect(.degrees(headTilt), anchor:UnitPoint(x:CuriousHeadTilt.neck.x/330, y:CuriousHeadTilt.neck.y/189))
            }
        } else {
            picture(base.cgImage!).overlay { eyeLayer(eyelidPhase) }
        }
    }

    @ViewBuilder private func eyeLayer(_ eyelidPhase: Int) -> some View {
        if pose == .full && !icon && gaze != .center && eyelidPhase != 3 {
            let layers = HeadArtwork.gazeLayers(for: coat, phase: eyelidPhase)
            let offset = gaze.pupilOffset
            let openness: [CGFloat] = [1, 0.64, 0.24, 0, 0.37, 0.75]
            GeometryReader { area in
                ZStack {
                    picture(layers.backing)
                    picture(layers.pupils)
                        .offset(x: area.size.width*0.020026*offset.x,
                                y: area.size.height*0.021477*offset.y*openness[eyelidPhase])
                        .mask { picture(layers.aperture) }
                }
            }.allowsHitTesting(false)
        } else if eyelidPhase > 0 {
            picture(HeadArtwork.eyelids(for: pose, coat: coat, phase: eyelidPhase))
                .allowsHitTesting(false)
                .transition(.identity)
        }
    }

    private func picture(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 3, orientation: .up)
            .interpolation(.high)
            .resizable()
            .aspectRatio(contentMode: .fit)
    }
}

