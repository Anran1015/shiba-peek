import AppKit
import SwiftUI
import Testing
@testable import ShibaPeek

@MainActor struct HeadPatArtworkTests {
    private func render(_ coat: PetCoat, at seconds: TimeInterval, reduced: Bool = false, mirrored: Bool = false) throws -> CGImage {
        let renderer = ImageRenderer(content: HeadPatArtwork(coat: coat, elapsed: seconds, reducedMotion: reduced, mirrored: mirrored)
            .frame(width: 330, height: 189)
            .scaleEffect(x: mirrored ? -1 : 1, y: 1)
            .padding(EdgeInsets(top: 64, leading: 24, bottom: 0, trailing: 24)))
        renderer.scale = 1
        return try #require(renderer.cgImage)
    }

    private func patch(_ image: CGImage, _ rect: CGRect) throws -> Data {
        let part = try #require(image.cropping(to: rect))
        return try #require(NSBitmapImageRep(cgImage: part).representation(using: .png, properties: [:]))
    }

    @Test(arguments: PetCoat.allCases)
    func headSettlesBeforeTwoTailFlicks(_ coat: PetCoat) throws {
        _ = NSApplication.shared
        let head = CGRect(x: 0, y: 0, width: 188, height: 221)
        let tail = CGRect(x: 212, y: 74, width: 118, height: 110)
        let shaking = try render(coat, at: 1.134)
        let still = try render(coat, at: 1.61)
        let first = try render(coat, at: 1.741)
        let second = try render(coat, at: 1.956)
        let restingHead = try patch(still, head), restingTail = try patch(still, tail)
        #expect(try patch(shaking, head) != restingHead)
        #expect(try patch(shaking, tail) == restingTail)
        for flick in [first, second] {
            #expect(try patch(flick, head) == restingHead)
            #expect(try patch(flick, tail) != restingTail)
        }
        #expect(try patch(first, tail) != patch(second, tail))
    }

    @Test func mirroringTheDogKeepsThePattingHandRightHanded() throws {
        _ = NSApplication.shared
        let left = try render(.black, at: 0.067)
        let right = try render(.black, at: 0.067, mirrored: true)
        // Sample only the approaching hand, above the hat. Its contact point moves
        // from x=108 to x=270 in the padded canvas, while its painted orientation stays fixed.
        let hand = CGRect(x: 74, y: 0, width: 110, height: 62)
        func visiblePixels(_ image: CGImage, at rect: CGRect) throws -> Set<Int> {
            let bitmap = NSBitmapImageRep(cgImage: try #require(image.cropping(to: rect)))
            var pixels = Set<Int>()
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                    pixels.insert(y * bitmap.pixelsWide + x)
                }
            }
            return pixels
        }
        let original = try visiblePixels(left, at: hand)
        let mirrored = try visiblePixels(right, at: hand.offsetBy(dx: 162, dy: 0))
        #expect(original.count > 500)
        // A flipped outer transform can round an antialias sample by one color level.
        #expect(original.symmetricDifference(mirrored).count <= 2)
    }

    @Test func reducedPoseIsHeldAndBeretAndCursorRecover() throws {
        _ = NSApplication.shared
        let all = CGRect(x: 0, y: 0, width: 378, height: 253)
        let held = try patch(render(.black, at: 0.2, reduced: true), all)
        #expect(try patch(render(.black, at: 0.75, reduced: true), all) == held)
        #expect(try patch(render(.black, at: 1, reduced: true), all) != held)
        #expect(HeadPatArtwork.beretOffset(at: 0.234, reducedMotion: false).height > 8)
        #expect(HeadPatArtwork.beretOffset(at: 1.8, reducedMotion: false) == .zero)
        #expect(HeadPatArtwork.handIsVisible(at: 0.234, reducedMotion: false))
        #expect(!HeadPatArtwork.handIsVisible(at: 1.2, reducedMotion: false))
    }
}
