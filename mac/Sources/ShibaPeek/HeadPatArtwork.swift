import ImageIO
import SwiftUI

/// Draw in the same 330 × 189 layout rectangle as the full resting Shiba.
/// The 24-pixel side gutters and 64-pixel top gutter let the ears and hand extend past it.
@MainActor struct HeadPatArtwork: View {
    let coat: PetCoat
    let elapsed: TimeInterval
    let reducedMotion: Bool
    var showHand = true
    /// The parent mirrors the whole pet. Counter-mirror just the hand around its contact point.
    var mirrored = false

    static func duration(reducedMotion: Bool) -> TimeInterval {
        reducedMotion ? clock.reducedDuration : clock.duration
    }

    static func handIsVisible(at elapsed: TimeInterval, reducedMotion: Bool) -> Bool {
        activeStep(at: elapsed, reducedMotion: reducedMotion).map { $0.opacity > 0.01 } ?? false
    }

    /// Offset of the release star's resting pin (99, 26), in upright native image pixels.
    static func beretOffset(at elapsed: TimeInterval, reducedMotion: Bool) -> CGSize {
        guard let step = activeStep(at: elapsed, reducedMotion: reducedMotion) else { return .zero }
        return CGSize(width: step.pin[0], height: step.pin[1])
    }

    var body: some View {
        GeometryReader { area in
            let x = area.size.width / 330
            let y = area.size.height / 189
            Canvas { graphics, _ in
                var context = graphics
                context.scaleBy(x: x, y: y)
                context.translateBy(x: 0, y: 64)
                Self.draw(in: context, coat: coat, elapsed: elapsed, reducedMotion: reducedMotion, showHand: showHand, mirrored: mirrored)
            }
            .frame(width: 378 * x, height: 253 * y)
            .offset(x: -24 * x, y: -64 * y)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let clock: Clock = {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        guard let url = bundle.url(forResource: "head-pat-motion", withExtension: "json", subdirectory: "Heads"),
              let data = try? Data(contentsOf: url), let clock = try? JSONDecoder().decode(Clock.self, from: data),
              !clock.steps.isEmpty else { preconditionFailure("Could not load head-pat motion") }
        return clock
    }()

    private static func activeStep(at elapsed: TimeInterval, reducedMotion: Bool) -> Step? {
        guard elapsed >= 0, elapsed < duration(reducedMotion: reducedMotion) else { return nil }
        if reducedMotion { return clock.reduced }
        return clock.steps[min(clock.steps.count - 1, Int(elapsed * clock.fps))]
    }

    private struct Clock: Decodable {
        let steps: [Step]
        let reduced: Step
        let fps: Double
        let duration: Double
        let reducedDuration: Double
    }

    private struct Step: Decodable {
        let expression, shake, tail: Int
        let head, hand: CGAffineTransform
        let opacity: Double
        let pin: [CGFloat]
    }

    private struct SheetLayout {
        let name: String
        let columns: Int
        let rect: CGRect
    }
    private static let expression = SheetLayout(name: "expression", columns: 6, rect: CGRect(x: 8, y: 0, width: 176, height: 154))
    private static let shake = SheetLayout(name: "shake", columns: 7, rect: CGRect(x: 10, y: 0, width: 170, height: 152))
    private static let tail = SheetLayout(name: "tail", columns: 9, rect: CGRect(x: 212, y: 10, width: 118, height: 110))
    private static let bodyRect = CGRect(x: 24, y: 0, width: 330, height: 189)
    private static let gloveRect = CGRect(x: 0, y: 0, width: 80, height: 60)

    // Only the moving regions are stored. ImageIO decodes a sheet once per coat/motion.
    private final class Sheet {
        let image: CGImage
        var cells: [Int: CGImage] = [:]
        init(name: String) {
            let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
            guard let url = bundle.url(forResource: name, withExtension: "webp", subdirectory: "Heads"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            else { preconditionFailure("Could not load head-pat sheet " + name) }
            image = cgImage
        }
        func cell(_ index: Int, layout: SheetLayout) -> CGImage {
            if let cell = cells[index] { return cell }
            let size = layout.rect.size
            let origin = CGPoint(x: CGFloat(index % layout.columns) * size.width,
                                 y: CGFloat(index / layout.columns) * size.height)
            guard let cell = image.cropping(to: CGRect(origin: origin, size: size)) else {
                preconditionFailure("Invalid head-pat sprite coordinates")
            }
            cells[index] = cell
            return cell
        }
    }
    private static var sheets: [String: Sheet] = [:]

    private static func drawCell(_ layout: SheetLayout, at index: Int, coat: PetCoat, in context: GraphicsContext) {
        let name = "head-pat-" + coat.rawValue + "-" + layout.name
        let sheet = sheets[name] ?? Sheet(name: name)
        sheets[name] = sheet
        let image = Image(decorative: sheet.cell(index, layout: layout), scale: 1)
        context.draw(image, in: layout.rect)
    }

    private static func draw(in context: GraphicsContext, coat: PetCoat, elapsed: TimeInterval, reducedMotion: Bool, showHand: Bool, mirrored: Bool) {
        guard let pose = activeStep(at: elapsed, reducedMotion: reducedMotion) else {
            context.draw(Image(decorative: HeadArtwork.image(coat.assetPrefix + "full").cgImage!, scale: 1), in: bodyRect)
            return
        }
        var body = context
        if pose.tail > 0 {
            // Remove the still tail beneath the moving curl, including its antialiased edge.
            var outside = Path(bodyRect)
            outside.addRect(tail.rect)
            body.clip(to: outside, style: FillStyle(eoFill: true))
        }
        body.draw(Image(decorative: HeadArtwork.image(coat.assetPrefix + "curious-underlay").cgImage!, scale: 1), in: bodyRect)
        if pose.tail > 0 { drawCell(tail, at: pose.tail, coat: coat, in: context) }
        if pose.shake >= 0 {
            drawCell(shake, at: pose.shake, coat: coat, in: context)
        } else {
            var head = context
            head.concatenate(pose.head)
            drawCell(expression, at: pose.expression, coat: coat, in: head)
        }
        if showHand && pose.opacity > 0 {
            var glove = context
            glove.opacity = pose.opacity
            if mirrored {
                // The wrist stays on the screen-right side of the finger in either orientation.
                let contactX = CGPoint(x: 108, y: 40).applying(pose.head).x
                glove.translateBy(x: 2 * contactX, y: 0)
                glove.scaleBy(x: -1, y: 1)
            }
            glove.concatenate(pose.hand)
            glove.draw(Image(decorative: HeadArtwork.image("head-pat-mitten").cgImage!, scale: 1), in: gloveRect)
        }
    }
}
