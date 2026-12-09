import Foundation

enum UsageAction: String {
    case wander, fetch, toss = "throw", solo, nap, card
    case dock, rest, wake, pet, tilt, drag, hide, show, quit
    case headPat = "head_pat", collapse = "card_close", takeBall = "take_ball", keepSolo = "keep_solo"
    case openCodex = "open_codex", openRemote = "open_remote", openCopilot = "open_copilot"
    case check = "update_check", autoCheck = "update_check_auto", update = "update_handoff"
    case automaticSolo = "solo_auto", automaticNap = "nap_auto", hoverCard = "card_hover"
}

private final class UsageTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class UsageTelemetry {
    private struct Day: Codable, Equatable {
        var key = UUID().uuidString.lowercased()
        var part = 0
        var counts: [String: Int]?
        var coat: String?
        var size: Int?
        var revision: Int?
        var dirty = false
    }
    private struct Store: Codable, Equatable {
        var enabled = false
        var days: [String: Day] = [:]
    }
    private struct Snapshot: Encodable {
        let day, key: String
        let part: Int
        let counts: [String: Int]
        let coat: String?, size: Int?, revision: Int?
        let platform = "mac"
    }

    private let file: URL, endpoint: URL?, now: () -> Date
    private let dates: DateFormatter
    private let session: URLSession
    private var state: Store
    private var upload: Task<Void, Never>?
    private var generation = 0
    var appearance: (() -> (coat: String, size: Int)?)?
    var enabled: Bool { state.enabled }

    static func installed() -> UsageTelemetry {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let configured = ProcessInfo.processInfo.environment["SHIBA_TELEMETRY_URL"] ?? Bundle.main.url(
            forResource: "telemetry-endpoint", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        let client = UsageTelemetry(file: root.appendingPathComponent("Shiba Peek/usage.json"), address: configured)
        // Maintainer runs opt in explicitly. A normal launch also clears any legacy queue.
        try? client.setEnabled(ProcessInfo.processInfo.environment["SHIBA_USAGE_STATS"] == "1")
        return client
    }

    init(file: URL, address: String?, now: @escaping () -> Date = Date.init) {
        self.file = file
        self.now = now
        let url = address.flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let local = ["127.0.0.1", "localhost", "[::1]"].contains(url?.host ?? "")
        endpoint = url?.host != nil && url?.user == nil && url?.password == nil && url?.query == nil && url?.fragment == nil &&
            (url?.scheme == "https" || (local && url?.scheme == "http")) ? url : nil
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 10
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        session = URLSession(configuration: config, delegate: UsageTransport(), delegateQueue: nil)
        dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.timeZone = TimeZone(secondsFromGMT: 0)
        dates.dateFormat = "yyyy-MM-dd"
        state = (try? JSONDecoder().decode(Store.self, from: Data(contentsOf: file))) ?? Store()
    }

    private func save(_ next: Store) throws {
        guard next != state else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        state = next
    }

    func setEnabled(_ value: Bool) throws {
        guard value != enabled else { return }
        generation += 1
        upload?.cancel()
        upload = nil
        var next = state
        next.enabled = value
        if !value {
            for key in Array(next.days.keys) where next.days[key]?.counts != nil {
                next.days[key]?.counts = nil
                next.days[key]?.coat = nil
                next.days[key]?.size = nil
                next.days[key]?.revision = nil
                next.days[key]?.dirty = false
                next.days[key]?.part += 1
            }
        }
        do { try save(next) } catch {
            if !value { state = next; try FileManager.default.removeItem(at: file) } else { throw error }
        }
        if value { heartbeat() }
    }

    private func observe(_ action: String?) {
        guard enabled else { return }
        let time = now(), today = dates.string(from: time)
        let oldest = dates.string(from: time.addingTimeInterval(-29 * 86400))
        var next = state
        next.days = next.days.filter { $0.key >= oldest }
        var day = next.days[today] ?? Day()
        if day.counts == nil { day.counts = [:]; day.dirty = true }
        if let current = appearance?(), day.coat != current.coat || day.size != current.size {
            day.coat = current.coat
            day.size = current.size
            day.revision = (day.revision ?? 0) + 1
            day.dirty = true
        }
        if let action {
            day.counts?[action, default: 0] += 1
            day.dirty = true
        }
        next.days[today] = day
        try? save(next)
    }

    func noteRunning() { observe(nil) }

    func record(_ action: UsageAction) { observe(action.rawValue) }
    func recordCoat(_ coat: PetCoat) { observe("coat_" + coat.rawValue) }
    func recordSize(_ percent: Int) { if (100...200).contains(percent) { observe("size_" + String(percent)) } }
    func recordSource(_ source: TaskSource) { observe("source_" + source.rawValue) }
    func recordLanguage(_ preference: LanguagePreference) { observe("language_" + preference.rawValue) }
    func recordPreview(_ mood: PetMood?) { observe("preview_" + (mood?.rawValue ?? "live")) }

    func heartbeat() {
        guard enabled else { return }
        observe(nil)
        guard upload == nil, let endpoint, state.days.values.contains(where: { $0.dirty }) else { return }
        let epoch = generation
        upload = Task { [weak self] in await self?.flush(to: endpoint, epoch: epoch) }
    }

    private func flush(to endpoint: URL, epoch: Int) async {
        defer { if generation == epoch { upload = nil } }
        let today = dates.string(from: now())
        for date in state.days.keys.sorted() where date <= today {
            guard generation == epoch, enabled, !Task.isCancelled else { return }
            guard let day = state.days[date], day.dirty, let counts = day.counts else { continue }
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("Shiba-Peek-Usage", forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try JSONEncoder().encode(Snapshot(day: date, key: day.key, part: day.part, counts: counts,
                    coat: day.coat, size: day.size, revision: day.revision))
                let (_, response) = try await session.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 204, generation == epoch else { return }
                if state.days[date] == day {
                    var next = state
                    next.days[date]?.dirty = false
                    try save(next)
                }
            } catch { return } // The durable snapshot will be retried on a later heartbeat.
        }
    }

    func waitForUpload() async { await upload?.value }
    deinit { session.invalidateAndCancel() }
}
