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
final class ReleaseReminders: NSObject {
    private static let releasesPage = URL(string: "https://github.com/Anran1015/shiba-peek/releases")!
    private static let unreadDot = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { _ in
        NSColor.systemRed.setFill()
        NSBezierPath(ovalIn: NSRect(x: 3.5, y: 3.5, width: 7, height: 7)).fill()
        return true
    }

    private let defaults: UserDefaults
    private let installed: PetRelease?
    private let fetch: () async throws -> PetRelease?
    private let openPage: (URL) -> Bool
    private let menuItems = NSHashTable<NSMenuItem>.weakObjects()
    private var preview: Bool
    private var timer: Timer?
    private var checking: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, version: String? = PetRelease.installedVersion,
         interactivePreview: Bool = false, fetch: @escaping () async throws -> PetRelease? = PetRelease.latest,
         openPage: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.defaults = defaults
        self.installed = version.flatMap { PetRelease(tag: "v" + $0) }
        self.preview = interactivePreview
        self.fetch = fetch
        self.openPage = openPage
    }

    var available: PetRelease? {
        guard let installed, let tag = defaults.string(forKey: "lastAnnouncedRelease"),
              let release = PetRelease(tag: tag), release.isNewer(than: installed) else { return nil }
        return release
    }

    @discardableResult
    func start() -> Task<Void, Never>? {
        guard timer == nil, installed != nil else { return checking }
        let day: TimeInterval = 86400
        let elapsed = (defaults.object(forKey: "lastReleaseCheck") as? Date).map { -$0.timeIntervalSinceNow } ?? day
        let timer = Timer.scheduledTimer(withTimeInterval: day, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        self.timer = timer
        if elapsed < 0 || elapsed >= day { return check() }
        timer.fireDate = Date(timeIntervalSinceNow: day - elapsed)
        return nil
    }

    @discardableResult
    func check() -> Task<Void, Never>? {
        guard let installed else { return nil }
        if let checking { return checking }
        defaults.set(Date(), forKey: "lastReleaseCheck")
        let task = Task { [weak self, fetch] in
            let result = try? await fetch()
            guard let self else { return }
            self.checking = nil
            guard let result, result.isNewer(than: installed),
                  self.available.map({ result.isNewer(than: $0) }) ?? true else { return }
            self.preview = false
            self.defaults.set(result.tag, forKey: "lastAnnouncedRelease")
            self.refreshMenus()
        }
        checking = task
        return task
    }

    func addItems(to menu: NSMenu) {
        let item = menu.addItem(withTitle: "版本更新", action: #selector(openRelease), keyEquivalent: "")
        item.target = self
        menuItems.add(item)
        refreshMenus()
    }

    private func refreshMenus() {
        let release = available
        let viewed = defaults.string(forKey: "lastDismissedRelease").flatMap(PetRelease.init(tag:))
        let unread = release.map { next in viewed.map { next.isNewer(than: $0) } ?? true } ?? preview
        let title = release.map { "查看新版 " + $0.tag } ?? (preview ? "查看新版（预览）" : "版本更新")
        for item in menuItems.allObjects {
            item.title = title
            item.image = unread ? Self.unreadDot : nil
            item.setAccessibilityLabel(unread ? title + "，未读" : title)
        }
    }

    @objc private func openRelease() {
        let release = available
        guard openPage(release?.page ?? Self.releasesPage) else { return }
        if let release { defaults.set(release.tag, forKey: "lastDismissedRelease") }
        preview = false
        refreshMenus()
    }
}
