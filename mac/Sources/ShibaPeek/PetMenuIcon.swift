import AppKit

@MainActor
enum PetMenuIcon {
    static func image() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            context.scaleBy(x: bounds.width / 32, y: bounds.height / 32)
            context.setFillColor(NSColor.black.cgColor)
            func toe(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ degrees: CGFloat) {
                context.saveGState()
                context.translateBy(x: x, y: y)
                context.rotate(by: degrees * .pi / 180)
                context.fillEllipse(in: CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry))
                context.restoreGState()
            }
            toe(5.1, 14, 3.15, 3.95, -25)
            toe(11.5, 7.8, 3.45, 4.05, -10)
            toe(20.5, 7.8, 3.45, 4.05, 10)
            toe(26.9, 14, 3.15, 3.95, 25)
            context.fillEllipse(in: CGRect(x: 8, y: 13.8, width: 16, height: 16))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Shiba Peek"
        return image
    }
}
