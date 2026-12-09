import AppKit

// Custom views and standard menu items share the same title column, even if AppKit widens the popup.
@MainActor
func menuColumn(in row: NSView) -> CGRect {
    let menuBounds = row.window?.contentView.map { row.convert($0.bounds, from: $0) } ?? row.bounds
    let inset: CGFloat = 31
    let left = max(row.bounds.minX, menuBounds.minX + inset)
    let right = min(row.bounds.maxX, menuBounds.maxX - inset)
    return CGRect(x: left, y: 0, width: max(0, right - left), height: row.bounds.height)
}

@MainActor
class PetSettingRow: NSView {
    private let caption: NSTextField
    static let focusGold = NSColor(srgbRed: 149/255, green: 101/255, blue: 0, alpha: 1)

    init(title: String) {
        caption = NSTextField(labelWithString: title)
        super.init(frame: NSRect(x: 0, y: 0, width: 310, height: 32))
        caption.font = .systemFont(ofSize: 12, weight: .medium)
        caption.textColor = .secondaryLabelColor
        addSubview(caption)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let column = menuColumn(in: self)
        caption.frame = caption.frame(forAlignmentRect: NSRect(x: column.minX, y: 8, width: 54, height: 16))
    }

    var valueFrame: NSRect {
        let column = menuColumn(in: self)
        return NSRect(x: column.minX + 58, y: 4, width: max(0, column.width - 58), height: 24)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let focused = window?.firstResponder as? NSControl, focused.superview === self else { return }
        Self.focusGold.setStroke()
        let ring = NSBezierPath(roundedRect: focused.frame.insetBy(dx: -1, dy: -1), xRadius: 6, yRadius: 6)
        ring.lineWidth = 2
        ring.stroke()
    }
}

private final class MenuSegments: NSSegmentedControl {
    override func becomeFirstResponder() -> Bool { defer { superview?.needsDisplay = true }; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { defer { superview?.needsDisplay = true }; return super.resignFirstResponder() }
}

private final class MenuSliderCell: NSSliderCell {
    private static let accent = NSColor(srgbRed: 197/255, green: 147/255, blue: 23/255, alpha: 1)

    override func drawBar(inside rect: NSRect, flipped: Bool) {
        let bar = NSRect(x: rect.minX, y: rect.midY - 2, width: rect.width, height: 4)
        let track = NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2)
        NSColor.quaternaryLabelColor.setFill()
        track.fill()
        let fill = NSRect(x: rect.minX, y: bar.minY, width: max(0, knobRect(flipped: flipped).midX - rect.minX), height: bar.height)
        Self.accent.setFill()
        NSBezierPath(roundedRect: fill, xRadius: 2, yRadius: 2).fill()
    }

    override func drawKnob(_ knobRect: NSRect) {
        let circle = NSRect(x: knobRect.midX - 7, y: knobRect.midY - 7, width: 14, height: 14)
        Self.accent.setFill()
        NSBezierPath(ovalIn: circle).fill()
    }
}

private final class MenuSlider: NSSlider {
    var trackingChange = false
    var commit: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        trackingChange = true
        super.mouseDown(with: event)
        trackingChange = false
        commit?()
    }
    override class var cellClass: AnyClass? { get { MenuSliderCell.self } set {} }
    override func becomeFirstResponder() -> Bool { defer { superview?.needsDisplay = true }; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { defer { superview?.needsDisplay = true }; return super.resignFirstResponder() }
}

@MainActor
class PetChoiceControl: PetSettingRow {
    let control: NSSegmentedControl
    private let selectedIndex: () -> Int
    private let select: (Int) -> Void

    init(title: String, labels: [String],
         selectedIndex: @escaping () -> Int, select: @escaping (Int) -> Void) {
        self.selectedIndex = selectedIndex
        self.select = select
        control = MenuSegments(labels: labels, trackingMode: .selectOne, target: nil, action: nil)
        super.init(title: title)
        control.segmentDistribution = .fillEqually
        control.controlSize = .regular
        control.segmentStyle = .rounded
        control.font = .systemFont(ofSize: 12)
        control.focusRingType = .none
        control.target = self
        control.action = #selector(change)
        control.setAccessibilityLabel(title)
        addSubview(control)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        control.frame = valueFrame
    }

    @objc private func change() {
        let index = control.selectedSegment
        if (0..<control.segmentCount).contains(index) { select(index) }
        refresh()
    }

    func refresh() { control.selectedSegment = selectedIndex() }
}

@MainActor
final class PetTaskSourceControl: PetChoiceControl {
    init(model: PetModel, didSelect: (() -> Void)? = nil) {
        let sources = TaskSource.allCases
        let labels = sources.map { $0 == .copilot ? "GHCP" : $0.title }
        super.init(title: L10n.text("任务来源", "Source"), labels: labels,
                   selectedIndex: { sources.firstIndex(of: model.taskSource)! }, select: { model.selectTaskSource(sources[$0]); didSelect?() })
        control.setAccessibilityLabel(TaskSource.menuTitle)
        if let index = sources.firstIndex(of: .copilot) {
            let fullName = TaskSource.copilot.title
            control.setToolTip(fullName, forSegment: index)
            let segments = control.cell?.accessibilityChildren() ?? []
            if segments.indices.contains(index), let segment = segments[index] as? NSAccessibilityProtocol {
                segment.setAccessibilityLabel(fullName)
            }
        }
    }
    required init?(coder: NSCoder) { nil }
}

@MainActor
final class PetCoatControl: PetChoiceControl {
    init(model: PetModel) {
        let coats = PetCoat.allCases
        super.init(title: L10n.text("毛色", "Coat"), labels: coats.map(\.title),
                   selectedIndex: { coats.firstIndex(of: model.coat)! }, select: { model.selectCoat(coats[$0]) })
        // CJK glyphs fill more of the em than the Latin source names beside them.
        if AppLanguage.language == .chinese { control.font = .systemFont(ofSize: 10.75) }
    }
    required init?(coder: NSCoder) { nil }
}

@MainActor
final class PetScaleControl: PetSettingRow {
    let slider: NSSlider
    private let model: PetModel
    private let percent = NSTextField(labelWithString: "")
    private static let scaleAt100Percent = PetModel.scaleRange.lowerBound

    init(model: PetModel) {
        self.model = model
        let base = Self.scaleAt100Percent
        slider = MenuSlider(value: model.scale / base * 100, minValue: 100,
                            maxValue: PetModel.scaleRange.upperBound / base * 100, target: nil, action: nil)
        super.init(title: L10n.text("大小", "Size"))
        percent.alignment = .right
        percent.textColor = .secondaryLabelColor
        percent.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        slider.focusRingType = .none
        (slider as? MenuSlider)?.commit = { [weak model] in model?.commitSize() }
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(changeSize)
        slider.setAccessibilityLabel(L10n.text("桌宠大小（百分比）", "Pet size (percent)"))
        addSubview(percent)
        addSubview(slider)
        updatePercent()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let value = valueFrame
        percent.frame = percent.frame(forAlignmentRect: NSRect(x: value.maxX - 36, y: 9, width: 36, height: 14))
        slider.frame = NSRect(x: value.minX, y: 5, width: max(1, value.width - 44), height: 22)
    }

    @objc private func changeSize() {
        slider.doubleValue = slider.doubleValue.rounded()
        model.resize(to: slider.doubleValue / 100 * Self.scaleAt100Percent)
        if (slider as? MenuSlider)?.trackingChange != true { model.commitSize() }
        updatePercent()
    }

    private func updatePercent() {
        percent.stringValue = String(Int(slider.doubleValue.rounded())) + "%"
        slider.setAccessibilityValueDescription(percent.stringValue)
    }

    func refresh() {
        slider.doubleValue = model.scale / Self.scaleAt100Percent * 100
        updatePercent()
    }
}
