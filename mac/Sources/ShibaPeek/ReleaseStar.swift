import SwiftUI

/// Clear padding makes the small beret pin easier to click.
struct ReleaseStar: View {
    static let target: CGFloat = 24
    let release: PetRelease
    let dismiss: (PetRelease) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        Button { dismiss(release) } label: {
            ZStack {
                Circle().fill(Color(red: 0.13, green: 0.40, blue: 0.76))
                Circle().strokeBorder(.white, lineWidth: 1)
                Path { path in
                    path.move(to: CGPoint(x: 8, y: 2.5))
                    for (x,y) in [(9.6,6.4),(13.5,8),(9.6,9.6),(8,13.5),(6.4,9.6),(2.5,8),(6.4,6.4)] {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                    path.closeSubpath()
                }.fill(.white)
            }
            .frame(width: 16, height: 16)
            .opacity(appeared || reduceMotion ? 1 : 0.55)
            .frame(width: Self.target, height: Self.target)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("有新版本 " + release.tag + " · 点一下收起")
        .accessibilityLabel("收起新版 " + release.tag + " 的提醒")
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.32)) { appeared = true } }
    }
}

struct BeretReleasePin<Content: View>: View {
    @ObservedObject var reminders: ReleaseReminders
    @ViewBuilder var placement: (ReleaseStar) -> Content
    var body: some View {
        if let version = reminders.badge {
            placement(ReleaseStar(release: version, dismiss: reminders.dismiss)).id(version.tag)
        }
    }
}

/// Artwork pixels from each cropped frame, ordered like the existing tail-twitch table:
/// stand, 24 walk frames, then 129 ledge frames. All three coats share the same beret.
@MainActor enum BeretPins {
    private static let pins: [CGPoint] = {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        guard let url = bundle.url(forResource: "beret-pins", withExtension: "json", subdirectory: "Heads"),
              let data = try? Data(contentsOf: url), let rows = try? JSONDecoder().decode([[Int]].self, from: data),
              rows.count == 154, rows.allSatisfy({ $0.count == 2 }) else { preconditionFailure("Invalid beret positions") }
        return rows.map { CGPoint(x: $0[0], y: $0[1]) }
    }()

    static func walking(_ model: PetModel, in r: CGRect) -> CGPoint {
        func point(frame: Int, ledge: Bool, right: Bool, inverted: Bool, wallRight: Bool, offset: CGFloat = 0) -> CGPoint {
            let px = pins[ledge ? 25 + frame : frame + 1]
            let unit = model.scale * (ledge ? LedgeArt.pixelToPoints : PetArtworkScale.walkPointPerPixel)
            let size = ledge ? LedgeArt.bounds[frame].size : CGSize(width: 328, height: 314)
            let left = wallRight ? r.maxX - size.width * unit : r.minX
            return CGPoint(x: left + (right ? size.width - px.x : px.x) * unit,
                           y: r.minY + offset + (inverted ? px.y : size.height - px.y) * unit)
        }
        if let blend = model.rimBlend {
            let walk = point(frame: -1, ledge: false, right: blend.walkRight, inverted: blend.ceiling, wallRight: blend.wallRight,
                             offset: CGFloat(blend.walkOffsetPixels) * PetArtworkScale.walkPointPerPixel * model.scale)
            let grip = point(frame: 105, ledge: true, right: blend.wallRight, inverted: false, wallRight: blend.wallRight)
            let t = CGFloat(blend.step) / 8
            return CGPoint(x: walk.x + (grip.x - walk.x) * t, y: walk.y + (grip.y - walk.y) * t)
        }
        return point(frame: model.ledgeFrame ?? model.walkFrame ?? -1, ledge: model.ledgeFrame != nil,
                     right: model.walkMirrored, inverted: model.walkInverted, wallRight: false)
    }
}
