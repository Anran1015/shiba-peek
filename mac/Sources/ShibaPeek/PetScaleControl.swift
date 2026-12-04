import AppKit

// AppKit can make the popup wider than the custom item view to fit its other rows.
// Measure from the popup edges so the two controls stay centered on the menu itself.
@MainActor
private func menuColumn(in row: NSView) -> CGRect {
    let menuBounds = row.window?.contentView.map { row.convert($0.bounds, from: $0) } ?? row.bounds
    let inset: CGFloat = 31 // leading edge of a standard menu item's text
    let left = max(row.bounds.minX, menuBounds.minX + inset)
    let right = min(row.bounds.maxX, menuBounds.maxX - inset)
    return CGRect(x: left, y: 0, width: max(0, right - left), height: row.bounds.height)
}

@MainActor
final class PetScaleControl: NSView {
    let slider: NSSlider
    private let model: PetModel
    private let label = NSTextField(labelWithString: "大小")
    private let percent = NSTextField(labelWithString: "")

    private static let scaleAt100Percent = PetModel.scaleRange.lowerBound

    init(model: PetModel) {
        self.model = model
        let base = Self.scaleAt100Percent
        slider = NSSlider(value: model.scale / base * 100, minValue: 100,
                          maxValue: PetModel.scaleRange.upperBound / base * 100, target: nil, action: nil)
        super.init(frame: NSRect(x: 0, y: 0, width: 216, height: 54))
        percent.alignment = .right
        percent.textColor = .secondaryLabelColor
        percent.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(changeSize)
        slider.setAccessibilityLabel("桌宠大小（百分比）")
        addSubview(label)
        addSubview(percent)
        addSubview(slider)
        updatePercent()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let column = menuColumn(in: self)
        let header = NSRect(x: column.minX, y: 30, width: column.width / 2, height: 18)
        label.frame = label.frame(forAlignmentRect: header)
        percent.frame = percent.frame(forAlignmentRect: header.offsetBy(dx: header.width, dy: 0))
        slider.frame = NSRect(x: column.minX, y: 6, width: column.width, height: 21)
    }

    @objc private func changeSize() {
        slider.doubleValue = slider.doubleValue.rounded()
        model.resize(to: slider.doubleValue / 100 * Self.scaleAt100Percent)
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


@MainActor
final class PetCoatControl: NSView {
    private let model: PetModel
    private let coats = Array(PetCoat.allCases)
    private let control: NSSegmentedControl

    init(model: PetModel) {
        self.model = model
        control = NSSegmentedControl(labels: PetCoat.allCases.map { $0.title }, trackingMode: .selectOne, target: nil, action: nil)
        super.init(frame: NSRect(x: 0, y: 0, width: 216, height: 38))
        control.segmentDistribution = .fillEqually
        control.segmentStyle = .rounded
        control.selectedSegment = coats.firstIndex(of: model.coat) ?? 0
        control.target = self
        control.action = #selector(changeCoat)
        control.setAccessibilityLabel("柴犬颜色")
        addSubview(control)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let column = menuColumn(in: self)
        control.frame = NSRect(x: column.minX, y: 7, width: column.width, height: 24)
    }

    @objc private func changeCoat() {
        guard coats.indices.contains(control.selectedSegment) else { return }
        model.selectCoat(coats[control.selectedSegment])
    }

    func refresh() { control.selectedSegment = coats.firstIndex(of: model.coat) ?? 0 }
}
