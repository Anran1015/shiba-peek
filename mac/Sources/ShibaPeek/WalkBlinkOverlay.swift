import SwiftUI

/// The patch and its position use the same gait frame as the body underneath.
/// The parent mirrors or inverts both together on the opposite edge of the screen.
@MainActor
struct WalkBlinkOverlay: View {
    let coat: PetCoat
    let frame: Int?
    let blink: HoverBlink

    private static let offsets: [[Int]] = {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        guard let url = bundle.url(forResource: "walk-blink-offsets", withExtension: "json", subdirectory: "Heads"),
              let data = try? Data(contentsOf: url), let rows = try? JSONDecoder().decode([[Int]].self, from: data),
              rows.count == 25, rows.allSatisfy({ $0.count == 2 }) else { preconditionFailure("Invalid walking eye positions") }
        return rows
    }()

    static func patch(coat: PetCoat, frame: Int?, phase: Int) -> (CGImage, CGRect) {
        let row = frame.map { $0 + 1 } ?? 0
        let atlas = HeadArtwork.image(coat.rawValue + "-walk-blink").cgImage!
        let w = atlas.width / 5, h = atlas.height / offsets.count
        let tile = CGRect(x: (phase - 1) * w, y: row * h, width: w, height: h)
        let location = offsets[row]
        return (atlas.cropping(to: tile)!, CGRect(x: location[0], y: location[1], width: w, height: h))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { _ in
            let phase = blink.phase(at: ContinuousClock().now)
            if phase > 0 {
                let (image, rect) = Self.patch(coat: coat, frame: frame, phase: phase)
                GeometryReader { area in
                    let sx = area.size.width / 328, sy = area.size.height / 314
                    Image(decorative: image, scale: 1).interpolation(.high).resizable()
                        .frame(width: rect.width * sx, height: rect.height * sy)
                        .position(x: rect.midX * sx, y: rect.midY * sy)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
