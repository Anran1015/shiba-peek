import Foundation

/// The latest successful result per chat. Its receipt belongs to the pet, independently
/// of whether Codex has marked the chat read or subsequently started another turn.
struct CompletionInbox: Codable {
    private struct Receipt: Codable, Equatable {
        let turnID: String?
        let started: Date?
        let finished: Date?
        var title: String?
        var otherTurnsAtDate: Set<String> = []
        var date: Date? { finished ?? started }

        init(_ activity: CodexThreadActivity) {
            turnID = activity.completionTurnID
            started = activity.turnStartedAt
            finished = activity.turnCompletedAt
            title = activity.title
        }

        func sameTurn(as other: Receipt) -> Bool {
            if let a = turnID, let b = other.turnID { return a == b }
            if let a = started, let b = other.started { return a == b }
            return date == other.date
        }
    }

    private var receipts: [String: Receipt] = [:]
    private static let key = "petCompletionReceipts.v1"

    static func load(from preferences: UserDefaults?, source: TaskSource = .codex) -> Self {
        guard let data = preferences?.data(forKey: source.key(key)), let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value
    }
    func save(to preferences: UserDefaults?, source: TaskSource = .codex) {
        if let preferences, let data = try? JSONEncoder().encode(self) { preferences.set(data, forKey: source.key(Self.key)) }
    }

    mutating func record(_ activity: CodexThreadActivity) -> Bool {
        var incoming = Receipt(activity)
        if var previous = receipts[activity.id] {
            if previous.sameTurn(as: incoming) {
                // A dismissed receipt is retained so repeated polling cannot resurrect it.
                guard previous.title != nil, previous.title != incoming.title else { return false }
                previous.title = incoming.title
                receipts[activity.id] = previous
                return true
            }
            if let date = previous.date, incoming.date.map({ $0 < date }) ?? (incoming.turnID == nil) { return false }
            // Some Codex histories resolve time only to the second. Remember all IDs
            // in that second, so reordering a poll cannot revive an acknowledged turn.
            if incoming.date == previous.date, let id = incoming.turnID, let priorID = previous.turnID {
                if previous.otherTurnsAtDate.contains(id) { return false }
                incoming.otherTurnsAtDate = previous.otherTurnsAtDate.union([priorID])
            }
        }
        receipts[activity.id] = incoming
        return true
    }

    mutating func dismiss(_ displayed: [CodexThreadActivity]) -> Bool {
        var changed = false
        for row in displayed where row.status == .awaitingReview {
            guard let receipt = receipts[row.id], receipt.title != nil, receipt.sameTurn(as: Receipt(row)) else { continue }
            receipts[row.id]?.title = nil
            changed = true
        }
        return changed
    }

    func rows(with live: [CodexThreadActivity]) -> [CodexThreadActivity] {
        let pending: [CodexThreadActivity] = receipts.compactMap { id, receipt in
            guard let title = receipt.title else { return nil }
            return CodexThreadActivity(id: id, title: title, cwd: nil, status: .awaitingReview, work: nil,
                                       turnStartedAt: receipt.started, turnCompletedAt: receipt.finished,
                                       updatedAt: receipt.date, completionTurnID: receipt.turnID)
        }.sorted {
            let a = $0.updatedAt ?? .distantPast, b = $1.updatedAt ?? .distantPast
            return a == b ? $0.id < $1.id : a > b
        }
        return live.filter { $0.status.requiresAttention } + pending + live.filter { !$0.status.requiresAttention }
    }
}

extension CodexThreadActivity {
    // A previous completion and a new running turn in the same chat may both be visible.
    var taskRowID: String { id + (status == .awaitingReview ? ":completed" : ":live") }
}
