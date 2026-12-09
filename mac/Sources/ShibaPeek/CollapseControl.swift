import AppKit
import SwiftUI

/// A floating panel is never key. Accept its first click across the entire button.
struct CardActionControl: NSViewRepresentable {
    let label: String
    let onPress: () -> Void

    func makeNSView(context: Context) -> CardActionButton {
        let button = CardActionButton(frame: .zero)
        button.title = ""
        button.isBordered = false
        button.isTransparent = true
        button.setAccessibilityLabel(label)
        button.toolTip = label
        button.target = button
        button.action = #selector(CardActionButton.performAction)
        button.onPress = onPress
        return button
    }

    func updateNSView(_ button: CardActionButton, context: Context) {
        button.setAccessibilityLabel(label)
        button.onPress = onPress
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CardActionButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 32, height: 28))
    }
}

final class CardActionButton: NSButton {
    var onPress: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
    @objc func performAction() { onPress?() }
}
