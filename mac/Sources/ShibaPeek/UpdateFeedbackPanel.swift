import AppKit

enum UpdateFeedback: Equatable {
    case checking, current(String), found(String), checkFailed, installing(String), installFailed(String), rolledBack
}

/// The menu closes after selection. Keep the result and retry action visible on the desktop.
@MainActor
final class UpdateFeedbackPanel: NSObject {
    private var window: NSPanel?
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton()
    private let spinner = NSProgressIndicator()
    private var action: () -> Void = {}
    private var phase: UpdateFeedback?

    func show(_ state: UpdateFeedback, action: @escaping () -> Void) {
        let panel = window ?? makePanel()
        let wasInstalling: Bool
        if case .installing = phase { wasInstalling = true } else { wasInstalling = false }
        self.phase = state
        self.action = action
        var busy = false
        var buttonTitle = "好"
        switch state {
        case .checking:
            title.stringValue = "正在检查更新…"; detail.stringValue = "正在查询 Shiba Peek 最新正式版。"; busy = true
        case .current(let tag):
            title.stringValue = "已是最新版本"; detail.stringValue = "你正在使用 Shiba Peek " + tag + "。"
        case .found(let tag):
            title.stringValue = "有新版本 " + tag; detail.stringValue = "更新后柴犬会自动重新启动。"; buttonTitle = "立即更新"
        case .checkFailed:
            title.stringValue = "暂时无法检查更新"; detail.stringValue = "请稍后再试，或检查网络连接。"; buttonTitle = "重试"
        case .installing(let text):
            title.stringValue = text; detail.stringValue = "更新完成后柴犬会自动重新启动。"; busy = true
        case .rolledBack:
            title.stringValue = "已恢复上一个版本"; detail.stringValue = "新版未能启动。你可以继续使用柴犬，稍后在菜单里重试。"
        case .installFailed(let message):
            title.stringValue = "更新未完成"; detail.stringValue = message; buttonTitle = "重试"
        }
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        spinner.isHidden = !busy
        button.title = buttonTitle
        button.isHidden = busy
        if case .installing = state, wasInstalling { return }
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 145),
                            styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Shiba Peek"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let content = panel.contentView!
        title.font = .boldSystemFont(ofSize: 15)
        detail.textColor = .secondaryLabelColor
        detail.maximumNumberOfLines = 4
        spinner.style = .spinning
        spinner.controlSize = .small
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(choose)
        button.keyEquivalent = "\r"
        for view in [title, detail, button, spinner] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            title.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            title.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 7),
            button.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
            button.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            spinner.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            spinner.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18)
        ])
        window = panel
        return panel
    }

    @objc private func choose() {
        window?.orderOut(nil)
        action()
    }
}
