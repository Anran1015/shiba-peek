import Foundation

enum TaskSource: String, CaseIterable {
    case off, codex, copilot

    var title: String {
        switch self {
        case .off: return "关闭"
        case .codex: return "Codex"
        case .copilot: return "GitHub Copilot"
        }
    }

    static func saved(in defaults: UserDefaults?) -> Self {
        if let value = defaults?.string(forKey: "petTaskSource") { return Self(rawValue: value) ?? .off }
        return defaults?.bool(forKey: "showCodexTaskStatus") == true ? .codex : .off
    }

    // Keep the original Codex keys so previously acknowledged turns stay acknowledged.
    func key(_ base: String) -> String { self == .codex ? base : base + "." + rawValue }

    func sessionURL(_ id: String) -> URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        switch self {
        case .off: return nil
        case .codex: return URL(string: "codex://threads/" + id)
        case .copilot: return CopilotActivityReader.sessionURL(for: id)
        }
    }
}
