import Foundation

nonisolated enum CodexActivityStatus {
    case idle
    case running
    case awaitingReview
    case awaitingFeedback
    case awaitingApproval
    case needsReview

    var requiresAttention: Bool {
        self == .awaitingFeedback || self == .awaitingApproval || self == .needsReview
    }

    var orderingPriority: Int {
        switch self {
        case .idle, .running:
            return 0
        case .awaitingReview:
            return 1
        case .awaitingFeedback, .awaitingApproval, .needsReview:
            return 2
        }
    }
}

nonisolated enum CodexWorkKind: Equatable {
    case command
    case tool
    case webSearch
    case commentary
    case reasoning
    case approval
    case userInput
    case completed
    case running
    case error
}

nonisolated struct CodexWorkDetail: Equatable {
    let kind: CodexWorkKind
    let text: String
}

nonisolated struct CodexThreadActivity: Identifiable, Equatable {
    static func displayTitle(name: String?, title: String?) -> String {
        let invisible = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        for candidate in [name, title].compactMap({ $0 }) {
            let text = candidate.trimmingCharacters(in: invisible)
            if !text.isEmpty { return text }
        }
        return "未命名任务"
    }

    let id: String
    let title: String
    let cwd: String?
    let status: CodexActivityStatus
    let work: CodexWorkDetail?
    let turnStartedAt: Date?
    let turnCompletedAt: Date?
    let updatedAt: Date?
    var completionTurnID: String? = nil
}
