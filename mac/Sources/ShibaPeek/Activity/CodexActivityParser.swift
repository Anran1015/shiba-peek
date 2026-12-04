import Foundation

nonisolated enum CodexActivityParser {
    private static let approvalMethods: Set<String> = [
        "item/commandExecution/requestApproval",
        "item/fileChange/requestApproval",
        "item/permissions/requestApproval",
        "applyPatchApproval",
        "execCommandApproval"
    ]

    static func activity(
        conversationID: String,
        state: [String: Any]
    ) -> CodexThreadActivity {
        let requests = state["requests"] as? [[String: Any]] ?? []
        let runtime = state["threadRuntimeStatus"] as? [String:Any]
        let flags = runtime?["type"] as? String == "active" ? (runtime?["activeFlags"] as? [String] ?? []) : []
        let hasApproval = flags.contains("waitingOnApproval") || requests.contains(where: isApprovalRequest)
        let hasFeedback = flags.contains("waitingOnUserInput") || (!requests.isEmpty && !hasApproval)

        let latest = turnSummaries(in: state).max(by: { $0.sortKey < $1.sortKey })
        let status: CodexActivityStatus
        if hasApproval {
            status = .awaitingApproval
        } else if hasFeedback {
            status = .awaitingFeedback
        } else if isRunning(state: state, requests: requests) {
            status = .running
        } else if state["hasUnreadTurn"] as? Bool == true {
            switch latest?.status {
            case "completed", nil: status = .awaitingReview // Legacy broadcasts can contain just the unread flag.
            case "failed", "interrupted", "cancelled", "canceled": status = .needsReview
            default: status = .idle
            }
        } else {
            status = .idle
        }

        let activeTurn = latestInProgressTurn(state: state)

        return CodexThreadActivity(
            id: conversationID,
            title: CodexThreadActivity.displayTitle(name: state["name"] as? String, title: state["title"] as? String),
            cwd: state["cwd"] as? String,
            status: status,
            work: workDescription(
                status: status,
                turn: activeTurn,
                requests: requests,
                hasApproval: hasApproval,
                hasFeedback: hasFeedback
            ),
            turnStartedAt: status == .awaitingReview ? latest?.startedAt : date(fromMilliseconds: activeTurn?["turnStartedAtMs"]),
            turnCompletedAt: status == .awaitingReview ? latest?.completedAt : nil,
            updatedAt: date(fromMilliseconds: state["updatedAt"]),
            completionTurnID: status == .awaitingReview && latest?.status == "completed" ? latest?.id : nil
        )
    }

    private static func workDescription(
        status: CodexActivityStatus,
        turn: [String: Any]?,
        requests: [[String: Any]],
        hasApproval: Bool,
        hasFeedback: Bool
    ) -> CodexWorkDetail? {
        switch status {
        case .idle:
            return nil
        case .needsReview:
            return CodexWorkDetail(kind: .error, text: "任务未完成，请回到 Codex 查看")
        case .awaitingReview:
            return CodexWorkDetail(
                kind: .completed,
                text: "任务已完成，等待查看"
            )
        case .running, .awaitingFeedback, .awaitingApproval:
            return currentWorkDescription(
                turn: turn,
                requests: requests,
                hasApproval: hasApproval,
                hasFeedback: hasFeedback
            )
        }
    }

    private static func isRunning(
        state: [String: Any],
        requests: [[String: Any]]
    ) -> Bool {
        if !requests.isEmpty {
            return true
        }

        if let runtime = state["threadRuntimeStatus"] as? [String: Any],
           runtime["type"] as? String == "active" {
            return true
        }

        guard
            let turnHistory = state["turnHistory"] as? [String: Any],
            let history = turnHistory["history"] as? [String: Any],
            let entities = history["entitiesByKey"] as? [String: Any]
        else {
            return false
        }

        return entities.values.contains { value in
            guard let turn = value as? [String: Any] else { return false }
            return turn["status"] as? String == "inProgress"
        }
    }

    private static func currentWorkDescription(
        turn: [String: Any]?,
        requests: [[String: Any]],
        hasApproval: Bool,
        hasFeedback: Bool
    ) -> CodexWorkDetail? {
        if hasApproval {
            return approvalDetail(from: requests)
        }

        if hasFeedback {
            return feedbackDetail(from: requests)
        }

        guard let turn else {
            return CodexWorkDetail(kind: .running, text: "正在执行")
        }

        let items = turn["items"] as? [[String: Any]] ?? []

        if let command = items.reversed().first(where: {
            $0["type"] as? String == "commandExecution"
                && $0["status"] as? String == "inProgress"
        })?["command"] as? String {
            return detail(kind: .command, text: "正在运行：\(command)")
        }

        if let toolCall = items.reversed().first(where: {
            $0["type"] as? String == "mcpToolCall"
                && $0["status"] as? String == "inProgress"
        }) {
            let name = [
                toolCall["server"] as? String,
                toolCall["tool"] as? String
            ]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ".")
            return detail(
                kind: .tool,
                text: name.isEmpty ? "正在运行工具" : "正在运行：\(name)"
            )
        }

        for item in items.reversed() {
            switch item["type"] as? String {
            case "agentMessage":
                guard item["phase"] as? String == "commentary",
                      let text = item["text"] as? String
                else {
                    continue
                }
                if let result = detail(kind: .commentary, text: text) {
                    return result
                }

            case "reasoning":
                guard let summaries = item["summary"] as? [String] else {
                    continue
                }
                if let result = summaries.reversed().compactMap({
                    detail(kind: .reasoning, text: $0)
                }).first {
                    return result
                }

            case "webSearch":
                let query = item["query"] as? String
                return detail(
                    kind: .webSearch,
                    text: query?.isEmpty == false
                        ? "正在搜索网页：\(query!)"
                        : "正在搜索网页"
                )

            default:
                continue
            }
        }

        return CodexWorkDetail(kind: .running, text: "正在执行")
    }

    private static func approvalDetail(
        from requests: [[String: Any]]
    ) -> CodexWorkDetail {
        if let description = requestDescription(
            from: requests.filter(isApprovalRequest),
            preferredKeys: [
                "reason", "question", "message", "description", "prompt",
                "text", "title", "header"
            ]
        ) {
            return CodexWorkDetail(kind: .approval, text: description)
        }

        return CodexWorkDetail(kind: .approval, text: "等待审批")
    }

    private static func feedbackDetail(
        from requests: [[String: Any]]
    ) -> CodexWorkDetail {
        if let description = requestDescription(
            from: requests,
            preferredKeys: [
                "question", "message", "prompt", "description", "reason",
                "text", "title", "header"
            ]
        ) {
            return CodexWorkDetail(kind: .userInput, text: description)
        }

        let asksForInput = requests
            .compactMap { $0["method"] as? String }
            .contains {
                $0.localizedCaseInsensitiveContains("requestUserInput")
                    || $0.localizedCaseInsensitiveContains("elicitation")
            }
        return CodexWorkDetail(
            kind: .userInput,
            text: asksForInput ? "等待用户回答" : "等待用户反馈"
        )
    }

    private static func isApprovalRequest(
        _ request: [String: Any]
    ) -> Bool {
        guard let method = request["method"] as? String else {
            return false
        }
        return isApprovalMethod(method)
    }

    private static func isApprovalMethod(_ method: String) -> Bool {
        approvalMethods.contains(method) || method.hasSuffix("/requestApproval")
    }

    /// Finds human-facing copy without depending on one request schema.
    ///
    /// Desktop IPC carries several request families (approval, user input and
    /// MCP elicitation), and their display text can be nested at different
    /// levels. Search the entire request payload one semantic key at a time so
    /// a specific `message` wins over a generic outer `title` such as a tool
    /// or server name.
    private static func requestDescription(
        from requests: [[String: Any]],
        preferredKeys: [String]
    ) -> String? {
        for key in preferredKeys {
            for request in requests {
                let sources = [request["params"], request]
                    .compactMap { $0 }
                for source in sources {
                    if let value = semanticString(
                        named: key,
                        in: source,
                        depth: 0
                    ) {
                        return value
                    }
                }
            }
        }
        return nil
    }

    private static func semanticString(
        named preferredKey: String,
        in value: Any,
        depth: Int
    ) -> String? {
        guard depth < 10 else { return nil }

        if let dictionary = value as? [String: Any] {
            for key in dictionary.keys.sorted()
            where isSemanticKey(key, matching: preferredKey) {
                guard let rawValue = dictionary[key] as? String,
                      let result = summarized(rawValue)
                else {
                    continue
                }
                return result
            }

            for key in dictionary.keys.sorted()
            where !isNonDescriptionContainer(key) {
                guard let nested = dictionary[key],
                      nested is [String: Any] || nested is [Any]
                else {
                    continue
                }
                if let result = semanticString(
                    named: preferredKey,
                    in: nested,
                    depth: depth + 1
                ) {
                    return result
                }
            }
        } else if let array = value as? [Any] {
            for element in array {
                if let result = semanticString(
                    named: preferredKey,
                    in: element,
                    depth: depth + 1
                ) {
                    return result
                }
            }
        }

        return nil
    }

    private static func isSemanticKey(
        _ candidate: String,
        matching preferredKey: String
    ) -> Bool {
        let normalized = candidate
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .lowercased()
        let preferred = preferredKey.lowercased()
        return normalized == preferred || normalized.hasSuffix(preferred)
    }

    private static func isNonDescriptionContainer(_ key: String) -> Bool {
        let normalized = key.lowercased()
        return ["options", "choices", "answers", "metadata"].contains(normalized)
    }

    private static func latestInProgressTurn(
        state: [String: Any]
    ) -> [String: Any]? {
        turns(in: state)
            .filter {
                $0["status"] as? String == "inProgress"
                    && $0["items"] is [[String: Any]]
            }
            .max {
                milliseconds($0["turnStartedAtMs"])
                    < milliseconds($1["turnStartedAtMs"])
            }
    }

    struct TurnSummary {
        let id: String
        let status: String
        let startedAt: Date?
        let completedAt: Date?
        // Old snapshots sometimes omit start times, especially for finished turns.
        var sortKey: (Date, String) { (startedAt ?? completedAt ?? .distantPast, id) }
    }

    static func turnSummaries(in state: [String: Any]) -> [TurnSummary] {
        entities(in: state).compactMap { key, turn in
            guard let status = turn["status"] as? String else { return nil }
            let id = (turn["turnId"] as? String) ?? (turn["id"] as? String) ?? key
            guard !id.isEmpty else { return nil }
            return TurnSummary(id: id, status: status,
                               startedAt: date(fromMilliseconds: turn["turnStartedAtMs"]),
                               completedAt: date(fromMilliseconds: turn["turnCompletedAtMs"] ?? turn["completedAtMs"] ?? turn["turnEndedAtMs"]))
        }
    }

    private static func entities(in state: [String:Any]) -> [String:[String:Any]] {
        guard let turnHistory = state["turnHistory"] as? [String: Any],
              let history = turnHistory["history"] as? [String: Any],
              let entities = history["entitiesByKey"] as? [String: Any] else { return [:] }
        return entities.compactMapValues { $0 as? [String:Any] }
    }

    private static func turns(in state: [String:Any]) -> [[String:Any]] {
        Array(entities(in: state).values)
    }

    private static func summarized(_ rawValue: String) -> String? {
        let latestLine = rawValue
            .components(separatedBy: .newlines)
            .compactMap(cleanMarkdown)
            .last

        guard let latestLine, !latestLine.isEmpty else { return nil }

        let maximumLength = 2_000
        guard latestLine.count > maximumLength else {
            return latestLine
        }
        return String(latestLine.prefix(maximumLength - 1)) + "…"
    }

    private static func cleanMarkdown(_ rawLine: String) -> String? {
        var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }

        line = replacingMatches(
            in: line,
            pattern: #"^\s{0,3}(?:#{1,6}\s+|>\s*|[-*+]\s+|\d+[.)]\s+)"#,
            template: ""
        )
        line = replacingMatches(
            in: line,
            pattern: #"!\[([^\]]*)\]\([^)]+\)"#,
            template: "$1"
        )
        line = replacingMatches(
            in: line,
            pattern: #"\[([^\]]+)\]\([^)]+\)"#,
            template: "$1"
        )
        line = replacingMatches(
            in: line,
            pattern: #"<[^>]+>"#,
            template: ""
        )

        for marker in ["**", "__", "~~", "`", "```"] {
            line = line.replacingOccurrences(of: marker, with: "")
        }

        line = line
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return line.isEmpty ? nil : line
    }

    private static func replacingMatches(
        in value: String,
        pattern: String,
        template: String
    ) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return value
        }
        let range = NSRange(value.startIndex..., in: value)
        return expression.stringByReplacingMatches(
            in: value,
            range: range,
            withTemplate: template
        )
    }

    private static func detail(
        kind: CodexWorkKind,
        text: String
    ) -> CodexWorkDetail? {
        guard let text = summarized(text) else { return nil }
        return CodexWorkDetail(kind: kind, text: text)
    }

    private static func milliseconds(_ value: Any?) -> Double {
        if let number = value as? NSNumber {
            return number.doubleValue
        }
        return value as? Double ?? 0
    }

    private static func date(fromMilliseconds value: Any?) -> Date? {
        guard value != nil else { return nil }
        return Date(timeIntervalSince1970: milliseconds(value) / 1_000)
    }
}
