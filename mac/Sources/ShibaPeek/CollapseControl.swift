import AppKit
import SwiftUI

/// A floating panel is never key. Accept its first click across the entire button.
struct CollapseControl: NSViewRepresentable {
    let onPress: () -> Void

    func makeNSView(context: Context) -> CardCollapseButton {
        let button = CardCollapseButton(frame: .zero)
        button.title = ""
        button.isBordered = false
        button.isTransparent = true
        button.setAccessibilityLabel("收起任务卡片")
        button.toolTip = "收起任务卡片"
        button.target = button
        button.action = #selector(CardCollapseButton.collapse)
        button.onPress = onPress
        return button
    }

    func updateNSView(_ button: CardCollapseButton, context: Context) {
        button.onPress = onPress
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CardCollapseButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 32, height: 28))
    }
}

final class CardCollapseButton: NSButton {
    var onPress: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
    @objc func collapse() { onPress?() }
}
