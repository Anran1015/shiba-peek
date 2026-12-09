import AppKit

/// Public release tags use vMAJOR.MINOR.PATCH on both platforms.
struct PetRelease: Equatable {
    let tag: String
    let numbers: [Int]
    var page: URL { URL(string: "https://github.com/Anran1015/shiba-peek/releases/tag/" + tag)! }

    init?(tag: String) {
        guard tag.first == "v" else { return nil }
        let fields = tag.dropFirst().split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3 else { return nil }
        var numbers: [Int] = []
        for field in fields {
            guard let value = Int(field), value >= 0, String(value) == field else { return nil }
            numbers.append(value)
        }
        self.tag = tag
        self.numbers = numbers
    }

    func isNewer(than other: PetRelease) -> Bool { other.numbers.lexicographicallyPrecedes(numbers) }

    static func published(in data: Data) -> Self? {
        struct Record: Decodable {
            struct Asset: Decodable { let name, state: String; let size: Int }
            let tag_name: String
            let published_at: String
            let draft, prerelease: Bool
            let assets: [Asset]
        }
        guard let record = try? JSONDecoder().decode(Record.self, from: data),
              !record.draft, !record.prerelease, ISO8601DateFormatter().date(from: record.published_at) != nil,
              record.assets.contains(where: { $0.name == "Shiba-Peek-Mac.zip" && $0.state == "uploaded" && $0.size > 0 }) else { return nil }
        return Self(tag: record.tag_name)
    }

    static var installedVersion: String? {
        if Bundle.main.bundleURL.pathExtension == "app" {
            return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        }
        // A local swift run has no application Info.plist. Use the same version as build.py.
        guard let url = Bundle.module.url(forResource: "ProductVersion", withExtension: "txt") else { return nil }
        return (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func latest() async throws -> Self? {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/Anran1015/shiba-peek/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Shiba-Peek", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return published(in: data)
    }
}

@MainActor
final class ReleaseReminders: NSObject, ObservableObject {
    private let defaults: UserDefaults
    private let installed: PetRelease?
    private let fetch: () async throws -> PetRelease?
    @Published private(set) var badge: PetRelease?
    private var timer: Timer?
    private var checking: Task<Void, Never>?
    private let openPage: (URL) -> Void

    init(defaults: UserDefaults = .standard,
         version: String? = PetRelease.installedVersion,
         fetch: @escaping () async throws -> PetRelease? = PetRelease.latest,
         openPage: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.defaults = defaults
        self.installed = version.flatMap { PetRelease(tag: "v" + $0) }
        self.fetch = fetch
        self.openPage = openPage
        super.init()
        refreshBadge()
    }

    var enabled: Bool { defaults.bool(forKey: "releaseRemindersEnabled") }
    private var lastAnnounced: PetRelease? { defaults.string(forKey: "lastAnnouncedRelease").flatMap(PetRelease.init(tag:)) }
    var available: PetRelease? {
        guard enabled, let installed, let lastAnnounced, lastAnnounced.isNewer(than: installed) else { return nil }
        return lastAnnounced
    }

    private func refreshBadge() {
        let dismissed = defaults.string(forKey: "lastDismissedRelease").flatMap(PetRelease.init(tag:))
        let next = available.flatMap { release in
            dismissed.map { release.isNewer(than: $0) } == false ? nil : release
        }
        if badge != next { badge = next }
    }

    func dismiss(_ release: PetRelease) {
        guard badge == release else { return }
        defaults.set(release.tag, forKey: "lastDismissedRelease")
        refreshBadge()
    }

    @discardableResult
    func setEnabled(_ on: Bool) -> Task<Void, Never>? {
        defaults.set(on, forKey: "releaseRemindersEnabled")
        return start(immediate: on)
    }

    @discardableResult
    func start(immediate: Bool = false) -> Task<Void, Never>? {
        timer?.invalidate()
        timer = nil
        checking?.cancel()
        checking = nil
        refreshBadge()
        guard enabled, installed != nil else { return nil }
        let day: TimeInterval = 86400
        let elapsed = (defaults.object(forKey: "lastReleaseCheck") as? Date).map { -$0.timeIntervalSinceNow } ?? day
        let due = immediate || elapsed < 0 || elapsed >= day
        timer = Timer.scheduledTimer(withTimeInterval: day, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        if due { return check() }
        timer?.fireDate = Date(timeIntervalSinceNow: day - elapsed)
        return nil
    }

    @discardableResult
    func check() -> Task<Void, Never>? {
        guard enabled, let installed, checking == nil else { return checking }
        defaults.set(Date(), forKey: "lastReleaseCheck")
        let task = Task { [weak self, fetch] in
            let result = try? await fetch()
            guard let self, !Task.isCancelled else { return }
            self.checking = nil
            guard self.enabled, let result, result.isNewer(than: installed),
                  self.lastAnnounced.map({ result.isNewer(than: $0) }) ?? true else { return }
            self.defaults.set(result.tag, forKey: "lastAnnouncedRelease")
            self.refreshBadge()
        }
        checking = task
        return task
    }

    func addItems(to menu: NSMenu) {
        let toggle = menu.addItem(withTitle: "提醒我有新版本", action: #selector(toggle(_:)), keyEquivalent: "")
        toggle.target = self
        let link = menu.addItem(withTitle: "", action: #selector(openRelease), keyEquivalent: "")
        link.target = self
        refresh(in: menu)
    }

    func refresh(in menu: NSMenu) {
        for item in menu.items where item.target === self {
            switch item.action {
            case #selector(toggle(_:)): item.state = enabled ? .on : .off
            case #selector(openRelease):
                item.isHidden = available == nil
                if let release = available { item.title = "查看新版 " + release.tag }
            default: break
            }
        }
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        setEnabled(!enabled)
        if let menu = sender.menu { refresh(in: menu) }
    }
    @objc private func openRelease() { if let release = available { openPage(release.page) } }
}
