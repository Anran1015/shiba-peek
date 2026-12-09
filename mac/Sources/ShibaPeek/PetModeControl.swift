import AppKit

@MainActor
final class PetModeControl: NSView {
    private static let order: [PetMode] = [.edge, .wander, .rest, .nap, .fetch, .solo]
    private let buttons = order.map(ModeButton.init(mode:))
    private let choose: (PetMode) -> Void

    init(selected: PetMode, choose: @escaping (PetMode) -> Void) {
        self.choose = choose
        super.init(frame: NSRect(x: 0, y: 0, width: 310, height: 92))
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(PetMode.groupTitle)
        for button in buttons {
            button.target = self
            button.action = #selector(selectMode(_:))
            addSubview(button)
        }
        refresh(selected: selected)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    func button(for mode: PetMode) -> NSButton {
        buttons[Self.order.firstIndex(of: mode)!]
    }

    func refresh(selected: PetMode) {
        for button in buttons {
            let active = button.mode == selected
            button.state = active ? .on : .off
            button.setAccessibilityValue(NSNumber(value: active))
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let column = menuColumn(in: self)
        let width = max(0, (column.width - 6) / 2)
        for (index, button) in buttons.enumerated() {
            let x = column.minX + CGFloat(index % 2) * (width + 6)
            let y = 3 + CGFloat(index / 2) * 30
            button.frame = NSRect(x: x, y: y, width: width, height: 26)
        }
    }

    @objc private func selectMode(_ button: ModeButton) {
        enclosingMenuItem?.menu?.cancelTracking()
        refresh(selected: button.mode)
        choose(button.mode)
    }

    fileprivate func moveFocus(from button: ModeButton, by offset: Int) -> Bool {
        guard let index = buttons.firstIndex(of: button) else { return false }
        let destination = index + offset
        guard buttons.indices.contains(destination) else { return false }
        return window?.makeFirstResponder(buttons[destination]) == true
    }
}

@MainActor
private final class ModeButton: NSButton {
    let mode: PetMode
    private static let honey = NSColor(srgbRed: 1, green: 232/255, blue: 163/255, alpha: 1)
    private static let gold = NSColor(srgbRed: 179/255, green: 136/255, blue: 36/255, alpha: 1)
    private static let brown = NSColor(srgbRed: 73/255, green: 52/255, blue: 10/255, alpha: 1)
    private static let focus = NSColor(srgbRed: 149/255, green: 101/255, blue: 0, alpha: 1)

    init(mode: PetMode) {
        self.mode = mode
        super.init(frame: .zero)
        title = mode.title
        setButtonType(.pushOnPushOff)
        isBordered = false
        focusRingType = .none
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let active = state == .on
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        let background = active ? Self.honey : NSColor.controlBackgroundColor
        (isHighlighted ? background.shadow(withLevel: 0.1) ?? background : background).setFill()
        outline.fill()
        (active ? Self.gold : NSColor.separatorColor).setStroke()
        outline.stroke()
        let caption = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: active ? .semibold : .regular),
            .foregroundColor: active ? Self.brown : NSColor.labelColor,
        ])
        let size = caption.size()
        caption.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
        if window?.firstResponder === self {
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 4, yRadius: 4)
            Self.focus.setStroke()
            ring.lineWidth = 2
            ring.stroke()
        }
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        let offset: Int
        switch event.specialKey {
        case .leftArrow: offset = -1
        case .rightArrow: offset = 1
        case .upArrow: offset = -2
        case .downArrow: offset = 2
        default:
            if event.charactersIgnoringModifiers == " " || event.charactersIgnoringModifiers == "\r" {
                performClick(nil)
            } else {
                super.keyDown(with: event)
            }
            return
        }
        if (superview as? PetModeControl)?.moveFocus(from: self, by: offset) != true {
            super.keyDown(with: event)
        }
    }
}
