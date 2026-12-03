import AppKit
import CWander

struct LedgeWindow {
    var id: CGWindowID
    var frame: CGRect
    var targetable = true

    // Other visible windows of regular apps (e.g. floating inspectors) can
    // occlude an edge. Only their normal-level windows can supply a ledge.
    static func canTarget(owner: pid_t, layer: Int, alpha: Double, regular: Bool) -> Bool? {
        guard owner != getpid(), layer >= 0, alpha >= 0.08 else { return nil }
        if layer > 0 && !regular { return nil }
        return layer == 0 && regular
    }

    /// WindowServer returns front-to-back Quartz bounds with the origin at the top
    /// of the primary display. The pet uses AppKit points and a bottom-left origin.
    @MainActor static func visible(on screen: NSScreen) -> [LedgeWindow] {
        guard let primary = NSScreen.screens.first,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        var result: [LedgeWindow] = []
        var regularOwners: [pid_t: Bool] = [:]
        for row in rows {
            guard let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let owner = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { continue }
            let regular = regularOwners[owner] ?? (NSRunningApplication(processIdentifier: owner)?.activationPolicy == .regular)
            regularOwners[owner] = regular
            let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            guard let targetable = canTarget(owner: owner, layer: layer, alpha: alpha, regular: regular),
                  let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value, id != 0,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let quartz = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
            let frame = CGRect(x: quartz.minX, y: primary.frame.maxY - quartz.maxY, width: quartz.width, height: quartz.height)
            if !frame.isEmpty && !frame.isInfinite && screen.frame.intersects(frame) {
                result.append(LedgeWindow(id: id, frame: frame, targetable: targetable))
                if result.count == 160 { break }
            }
        }
        return result
    }
}

@MainActor enum LedgeArt {
    static let count = 129
    static let pixelToPoints = PetArtworkScale.ledgePointPerPixel
    static let corner = CGPoint(x: 213, y: 181)
    static let bounds: [CGRect] = {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        guard let url = bundle.url(forResource: "ledge-bounds", withExtension: "json", subdirectory: "Heads"),
              let data = try? Data(contentsOf: url), let rows = try? JSONDecoder().decode([[Int]].self, from: data),
              rows.count == count && rows.allSatisfy({ $0.count == 4 }) else { preconditionFailure("Missing ledge frame geometry") }
        return rows.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
    }()
    private static var lastBitmap: (PetCoat, Int, NSBitmapImageRep)?

    static func sprite(coat: PetCoat, frame: Int) -> NSBitmapImageRep {
        if let (oldCoat, oldFrame, bitmap) = lastBitmap, oldCoat == coat, oldFrame == frame { return bitmap }
        let page = HeadArtwork.image(coat.rawValue + "-ledge-" + String(frame / 24)).cgImage!
        let tile = frame % 24
        let crop = bounds[frame].offsetBy(dx: CGFloat(tile % 6 * (page.width / 6)), dy: CGFloat(tile / 6 * (page.height / 4)))
        let bitmap = NSBitmapImageRep(cgImage: page.cropping(to: crop)!)
        lastBitmap = (coat, frame, bitmap)
        return bitmap
    }

    /// Sprite bounds (AppKit) anchored at a window corner, retaining the registered
    /// source offset when moving between animation cells of different opaque sizes.
    static func rect(frame: Int, anchor: CGPoint, mirrored: Bool, scale: CGFloat) -> CGRect {
        let crop = bounds[frame], unit = pixelToPoints * scale
        let x = mirrored ? corner.x - crop.maxX : crop.minX - corner.x
        return CGRect(x: anchor.x + x * unit, y: anchor.y + (corner.y - crop.maxY) * unit,
                      width: crop.width * unit, height: crop.height * unit)
    }
}

/// The lab's route runs in unscaled AppKit points. Window IDs are kept only for
/// the active route; every fresh WindowServer sample can move or invalidate it.
struct WindowLedgeRoute {
    private(set) var state = Wander()
    let motionUnit: CGFloat
    struct Sample {
        let position: CGPoint      // foot centre for walking, window corner for climbing
        let mirrored: Bool
        let walkFrame: Int?
        let ledgeFrame: Int?
        let finished: Bool
    }

    private let entryFrame: Int

    /// Use the nose from the same heading at both ends of a horizontal step.
    /// A direction flip alone must never sweep the nose through a window.
    enum Encounter { case clear, blocked, climb(WindowLedgeRoute) }

    @MainActor static func encounter(stepFrom origin: CGPoint, to next: CGPoint, size: CGSize, screen: CGRect, scale: CGFloat, windows: [LedgeWindow], inverted: Bool = false) -> Encounter {
        let right = next.x > origin.x
        guard next.x != origin.x && next.y == origin.y && scale > 0 else { return .clear }
        let noseOffset = size.width * (right ? 0.74 : 0.26)
        let before = origin.x + noseOffset, after = next.x + noseOffset
        let noseY = origin.y + size.height * (inverted ? 0.42 : 0.58)
        // The narrow swept interval is almost always empty; poll WindowServer
        // separately and avoid marshalling the whole list on ordinary walk ticks.
        guard windows.contains(where: { row in
            let edge = right ? row.frame.minX : row.frame.maxX
            return row.targetable && edge >= min(before,after) && edge <= max(before,after)
                && noseY >= row.frame.minY && noseY <= row.frame.maxY
        }) else { return .clear }
        let unit = PetArtworkScale.ledgeMotionUnit * scale
        let safe = Self.normalized(screen, scale: unit)
        let rows = Self.normalized(windows, scale: unit)
        let hit = rows.withUnsafeBufferPointer {
            w_contact(safe, $0.baseAddress, $0.count, before / unit, after / unit, noseY / unit, origin.y / unit)
        }
        if hit < 0 { return .blocked }
        guard hit > 0 else { return .clear }
        let window = windows[hit-1]
        let wall = right ? window.frame.minX : window.frame.maxX
        let footX = wall - noseOffset + size.width / 2
        let gap = (window.frame.maxY - origin.y) / unit
        func drop(_ index: Int) -> CGFloat { (LedgeArt.bounds[index].maxY - LedgeArt.corner.y) * (LedgeArt.pixelToPoints / PetArtworkScale.ledgeMotionUnit) }
        // If the nose meets the wall just beneath the roof, begin the crest at
        // the frame whose lowest paw is already at this walking height.
        let entryFrame = gap >= drop(0) ? 0 : (0...104).min { abs(drop($0)-gap) < abs(drop($1)-gap) }!
        let midOffset = (LedgeArt.bounds[entryFrame].midX - LedgeArt.corner.x) * (LedgeArt.pixelToPoints / PetArtworkScale.ledgeMotionUnit) * (right ? -1 : 1)
        var state = Wander()
        w_attach(&state, safe, rows[hit-1], right ? 1 : -1, footX / unit, origin.y / unit,
                 midOffset, drop(entryFrame), Double(entryFrame) / 104, (noseY-origin.y)/unit)
        return .climb(WindowLedgeRoute(state: state, motionUnit: unit, entryFrame: entryFrame))
    }

    private static func normalized(_ rect: CGRect, scale: CGFloat) -> WRect {
        WRect(x: rect.minX / scale, y: rect.minY / scale, w: rect.width / scale, h: rect.height / scale)
    }
    private static func normalized(_ windows: [LedgeWindow], scale: CGFloat) -> [WWindow] {
        windows.map { WWindow(id: $0.id, rect: normalized($0.frame, scale: scale), targetable: $0.targetable) }
    }

    mutating func advance(windows: [LedgeWindow], elapsed: TimeInterval, foot: CGPoint) -> Sample {
        let rows = Self.normalized(windows, scale: motionUnit)
        rows.withUnsafeBufferPointer { w_tick(&state, $0.baseAddress, $0.count, elapsed) }
        if state.detached {
            // Losing a window changes the surface, not our height in the world.
            return Sample(position: foot, mirrored: state.heading > 0, walkFrame: nil, ledgeFrame: nil, finished: true)
        }
        var anchor = CGPoint(x: state.x * motionUnit, y: state.y * motionUnit)
        let phase = state.phase
        var frame: Int?
        if phase == W_GRIP || phase == W_RELEASE { frame = entryFrame }
        else if phase == W_CREST || phase == W_UNCREST {
            let t = phase == W_CREST ? state.progress : 1 - state.progress
            frame = min(104, max(0, Int((104 * t).rounded())))
            if let window = windows.first(where: { $0.id == state.anchor }) {
                anchor = CGPoint(x: state.side == 1 ? window.frame.minX : window.frame.maxX, y: window.frame.maxY)
            }
        } else if phase == W_ASCEND || phase == W_DESCEND {
            // Phase is pinned to the corner: upward and downward travel follow the
            // same planted-paw cycle in reverse. Each cycle spans 20 unscaled points.
            if let window = windows.first(where: { $0.id == state.anchor }) {
                let remaining = max(0, (window.frame.maxY - anchor.y) / motionUnit)
                let step = Int(floor(remaining / 20 * 24)) % 24
                frame = remaining < 1 ? 0 : 105 + (24 - step) % 24
            } else { frame = 0 }
        }
        let walking = phase == W_ROOF
        return Sample(position: anchor, mirrored: frame == nil ? state.facing > 0 : state.side == 1,
                      walkFrame: walking ? Int(state.gait * PetArtworkScale.ledgeMotionUnit / PetArtworkScale.walkMotionUnit / 11.83 * 24) % 24 : nil,
                      ledgeFrame: frame, finished: phase == W_FINISHED)
    }
}
