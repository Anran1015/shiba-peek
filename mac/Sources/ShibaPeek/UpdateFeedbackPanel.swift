import AppKit

enum UpdateProgress: Equatable {
    case confirming, preparing, downloading, readingPreview, verifying, restarting

    var title: String {
        switch self {
        case .confirming: return L10n.text("正在确认最新版本…", "Checking the latest release…")
        case .preparing: return L10n.text("正在准备更新…", "Preparing the update…")
        case .downloading: return L10n.text("正在下载更新…", "Downloading the update…")
        case .readingPreview: return L10n.text("正在读取本地预览…", "Reading the local preview…")
        case .verifying: return L10n.text("正在校验安装包…", "Verifying the update package…")
        case .restarting: return L10n.text("正在重新启动桌宠…", "Restarting Shiba Peek…")
        }
    }
}

enum UpdateFeedback: Equatable {
    case checking, current(String), found(String), checkFailed, installing(UpdateProgress), installFailed(UpdateFailure), rolledBack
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

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshLanguage(_:)), name: .shibaLanguageDidChange, object: nil)
    }

    @objc private func refreshLanguage(_ notification: Notification) {
        if let phase, window?.isVisible == true { render(phase) }
    }

    func show(_ state: UpdateFeedback, action: @escaping () -> Void) {
        let panel = window ?? makePanel()
        let wasInstalling: Bool
        if case .installing = phase { wasInstalling = true } else { wasInstalling = false }
        self.phase = state
        self.action = action
        render(state)
        if case .installing = state, wasInstalling { return }
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    private func render(_ state: UpdateFeedback) {
        var busy = false
        var buttonTitle = L10n.text("好", "OK")
        switch state {
        case .checking:
            title.stringValue = L10n.text("正在检查更新…", "Checking for updates…")
            detail.stringValue = L10n.text("正在查询 Shiba Peek 最新正式版。", "Looking for the latest Shiba Peek release.")
            busy = true
        case .current(let tag):
            title.stringValue = L10n.text("已是最新版本", "You’re up to date")
            detail.stringValue = L10n.text("你正在使用 Shiba Peek \(tag)。", "You’re using Shiba Peek \(tag).")
        case .found(let tag):
            title.stringValue = L10n.text("有新版本 \(tag)", "Shiba Peek \(tag) is available")
            detail.stringValue = L10n.text("更新后柴犬会自动重新启动。", "Shiba Peek will restart after the update.")
            buttonTitle = L10n.text("立即更新", "Update now")
        case .checkFailed:
            title.stringValue = L10n.text("暂时无法检查更新", "Couldn’t check for updates")
            detail.stringValue = L10n.text("请稍后再试，或检查网络连接。", "Check your connection or try again later.")
            buttonTitle = L10n.text("重试", "Try again")
        case .installing(let progress):
            title.stringValue = progress.title
            detail.stringValue = L10n.text("更新完成后柴犬会自动重新启动。", "Shiba Peek will restart when the update finishes.")
            busy = true
        case .rolledBack:
            title.stringValue = L10n.text("已恢复上一个版本", "Previous version restored")
            detail.stringValue = L10n.text("新版未能启动。你可以继续使用柴犬，稍后在菜单里重试。", "The update couldn’t start. You can keep using Shiba Peek and try again later from the menu.")
        case .installFailed(let failure):
            title.stringValue = L10n.text("更新未完成", "Update didn’t finish")
            detail.stringValue = failure.message
            buttonTitle = L10n.text("重试", "Try again")
        }
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        spinner.isHidden = !busy
        button.title = buttonTitle
        button.isHidden = busy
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
