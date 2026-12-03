import AppKit

@MainActor
final class PetScaleControl: NSView {
    let slider: NSSlider
    private let model: PetModel
    private let percent = NSTextField(labelWithString: "")

    init(model: PetModel) {
        self.model = model
        let range = PetModel.scaleRange
        slider = NSSlider(value: model.scale * 100, minValue: range.lowerBound * 100,
                          maxValue: range.upperBound * 100, target: nil, action: nil)
        super.init(frame: NSRect(x: 0, y: 0, width: 216, height: 54))
        let label = NSTextField(labelWithString: "大小")
        label.frame = NSRect(x: 16, y: 30, width: 80, height: 18)
        percent.frame = NSRect(x: 118, y: 30, width: 81, height: 18)
        percent.alignment = .right
        percent.textColor = .secondaryLabelColor
        percent.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        slider.frame = NSRect(x: 14, y: 6, width: 188, height: 21)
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

    @objc private func changeSize() {
        model.resize(to: slider.doubleValue.rounded() / 100)
        updatePercent()
    }

    private func updatePercent() {
        percent.stringValue = String(Int((model.scale * 100).rounded())) + "%"
    }
}
