import Foundation

enum TaskSource: String, CaseIterable {
    case off, codex, copilot

    static var menuTitle: String { L10n.text("任务来源", "Task source") }

    var title: String {
        switch self {
        case .off: return L10n.text("关闭", "Off")
        case .codex: return "Codex"
        case .copilot: return "GitHub Copilot"
        }
    }

    var waitingText: String { L10n.text("等待连接 \(title)", "Waiting for \(title)") }
    var connectedText: String { L10n.text("已连接 \(title)", "Connected to \(title)") }

    static func saved(in defaults: UserDefaults?) -> Self {
        if let value = defaults?.string(forKey: "petTaskSource") { return Self(rawValue: value) ?? .off }
        return defaults?.bool(forKey: "showCodexTaskStatus") == true ? .codex : .off
    }

    // Keep the original Codex keys so previously acknowledged turns stay acknowledged.
    func key(_ base: String) -> String { self == .codex ? base : base + "." + rawValue }

    func sessionURL(_ id: String, hostID: String? = nil) -> URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        switch self {
        case .off: return nil
        case .codex:
            var url = URLComponents(string: "codex://threads/" + id)
            if let hostID { url?.queryItems = [URLQueryItem(name: "hostId", value: hostID)] }
            return url?.url
        case .copilot: return CopilotActivityReader.sessionURL(for: id)
        }
    }
}
