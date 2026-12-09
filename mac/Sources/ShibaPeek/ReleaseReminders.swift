import AppKit

/// Public release tags use vMAJOR.MINOR.PATCH on both platforms.
struct PetRelease: Equatable {
    let tag: String
    let numbers: [Int]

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
              ["Shiba-Peek-Mac.zip", "SHA256SUMS.txt"].allSatisfy({ name in
                  record.assets.contains { $0.name == name && $0.state == "uploaded" && $0.size > 0 }
              }) else { return nil }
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
        do {
            let (data, response) = try await session.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 200 { return published(in: data) }
        } catch { try Task.checkCancellation() }
        // Shared IPs can exhaust GitHub’s anonymous API quota. The public latest-release
        // redirect is independent of that quota and identifies the same published release.
        let base = "https://github.com/Anran1015/shiba-peek/releases/"
        func head(_ path: String) async throws -> HTTPURLResponse? {
            var request = URLRequest(url: URL(string: base + path)!)
            request.httpMethod = "HEAD"
            request.setValue("Shiba-Peek", forHTTPHeaderField: "User-Agent")
            let (_, response) = try await session.data(for: request, delegate: ReleaseRedirectStopper())
            return response as? HTTPURLResponse
        }
        guard let latest = try await head("latest"), (300..<400).contains(latest.statusCode),
              let location = latest.value(forHTTPHeaderField: "Location"), let release = tagFromRedirect(location) else { return nil }
        for name in ["Shiba-Peek-Mac.zip", "SHA256SUMS.txt"] {
            guard let asset = try await head("download/" + release.tag + "/" + name) else { return nil }
            if asset.statusCode == 200 { continue }
            guard (300..<400).contains(asset.statusCode),
                  let value = asset.value(forHTTPHeaderField: "Location"), let url = URL(string: value),
                  url.scheme == "https", ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(url.host) else { return nil }
        }
        return release
    }

    static func tagFromRedirect(_ location: String) -> Self? {
        let prefix = "https://github.com/Anran1015/shiba-peek/releases/tag/"
        guard location.hasPrefix(prefix) else { return nil }
        return Self(tag: String(location.dropFirst(prefix.count)))
    }
}

private final class ReleaseRedirectStopper: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class ReleaseReminders: NSObject, NSMenuItemValidation {
    typealias Install = (String, ReleaseInstaller.Preview?, @escaping @MainActor (UpdateProgress) -> Void) async throws -> Void
    typealias Present = (UpdateFeedback, @escaping () -> Void) -> Void

    // Without a state image AppKit collapses the gutter in a menu of custom controls.
    private static let emptyGutter = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { _ in true }
    private static let unreadDot = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { _ in
        NSColor.systemRed.setFill()
        NSBezierPath(ovalIn: NSRect(x: 3.5, y: 3.5, width: 7, height: 7)).fill()
        return true
    }
    var recordUsage: ((UsageAction) -> Void)?
    private let defaults: UserDefaults
    private let installed: PetRelease?
    private let fetch: () async throws -> PetRelease?
    private let install: Install
    private let present: Present
    private let quit: @MainActor () -> Void
    private let preview: ReleaseInstaller.Preview?
    private let menuItems = NSHashTable<NSMenuItem>.weakObjects()
    private var timer: Timer?
    private var checking: Task<Void, Never>?
    private var latestConfirmed: PetRelease?
    private var manualCheck = false
    private(set) var installation: Task<Void, Never>?
    private var installStatus: UpdateProgress?

    init(defaults: UserDefaults = .standard, version: String? = PetRelease.installedVersion,
         preview: ReleaseInstaller.Preview? = nil, fetch: @escaping () async throws -> PetRelease? = PetRelease.latest,
         install: @escaping Install = { try await ReleaseInstaller().install(version: $0, preview: $1, progress: $2) },
         present: Present? = nil, quit: @escaping @MainActor () -> Void = { NSApp.terminate(nil) }) {
        self.defaults = defaults
        self.installed = version.flatMap { PetRelease(tag: "v" + $0) }
        self.preview = preview
        self.fetch = fetch
        self.install = install
        self.present = present ?? UpdateFeedbackPanel().show
        self.quit = quit
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged(_:)), name: .shibaLanguageDidChange, object: nil)
    }

    static func localPreview(arguments: [String]) -> ReleaseInstaller.Preview? {
        func argument(after option: String) -> String? {
            guard let index = arguments.firstIndex(of: option), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        guard let directory = argument(after: "--preview-update-directory"), directory.hasPrefix("/"),
              let sha = argument(after: "--preview-update-sha256"), sha.utf8.count == 64,
              sha.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return .init(directory: URL(fileURLWithPath: directory, isDirectory: true), expectedSHA256: sha)
    }

    var available: PetRelease? {
        guard let installed, let tag = defaults.string(forKey: "lastAnnouncedRelease"),
              let release = PetRelease(tag: tag), release.isNewer(than: installed) else { return nil }
        return release
    }
    private var usePreview: Bool { preview != nil && available == nil && installed != nil }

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
    func check(manually: Bool = false) -> Task<Void, Never>? {
        guard let installed, installStatus == nil else { return nil }
        if manually {
            manualCheck = true
            present(.checking, {})
            refreshMenus()
        }
        if let checking { return checking }
        defaults.set(Date(), forKey: "lastReleaseCheck")
        timer?.fireDate = Date(timeIntervalSinceNow: 86400)
        let task = Task { [weak self, fetch] in
            let latest = try? await fetch()
            guard let self else { return }
            let showResult = self.manualCheck && self.installStatus == nil
            self.checking = nil
            self.latestConfirmed = latest
            self.manualCheck = false
            if let latest {
                if self.installStatus == nil { self.recordUsage?(showResult ? .check : .autoCheck) }
                // A fresh successful check also retires releases that have been withdrawn.
                if latest.isNewer(than: installed) { self.defaults.set(latest.tag, forKey: "lastAnnouncedRelease") }
                else { self.defaults.removeObject(forKey: "lastAnnouncedRelease") }
            }
            self.refreshMenus()
            guard showResult else { return }
            if latest == nil {
                self.present(.checkFailed, { [weak self] in self?.check(manually: true) })
            } else if let release = self.available {
                self.present(.found(release.tag), { [weak self] in self?.performUpdateAction() })
            } else {
                self.present(.current(installed.tag), {})
            }
        }
        checking = task
        return task
    }

    func showRecovery() { present(.rolledBack, {}) }

    func addItems(to menu: NSMenu) {
        let item = menu.addItem(withTitle: L10n.text("检查更新", "Check for updates"), action: #selector(performUpdateAction), keyEquivalent: "")
        item.target = self
        menuItems.add(item)
        refreshMenus()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { installed != nil && installStatus == nil && !manualCheck }

    @objc private func languageChanged(_ notification: Notification) { refreshMenus() }

    private func refreshMenus() {
        let target = available
        let hasUpdate = target != nil || usePreview
        let title: String
        if let installStatus { title = installStatus.title }
        else if manualCheck { title = L10n.text("正在检查更新…", "Checking for updates…") }
        else if let target { title = L10n.text("更新到 \(target.tag)", "Update to \(target.tag)") }
        else { title = usePreview ? L10n.text("安装本机预览更新", "Install local preview update") : L10n.text("检查更新", "Check for updates") }
        let showsDot = hasUpdate && installStatus == nil
        for item in menuItems.allObjects {
            item.title = title
            item.isEnabled = validateMenuItem(item)
            // The state gutter lines up with mode checkmarks without indenting this action’s title.
            item.offStateImage = showsDot ? Self.unreadDot : Self.emptyGutter
            item.setAccessibilityLabel(showsDot ? L10n.text("\(title)，有可用更新", "\(title), update available") : title)
        }
    }

    @objc func performUpdateAction() {
        guard installation == nil, installStatus == nil, let installed else { return }
        let local = usePreview ? preview : nil
        guard let target = available ?? (local != nil ? installed : nil) else { check(manually: true); return }
        func progress(_ state: UpdateProgress) {
            installStatus = state
            refreshMenus()
            present(.installing(state), {})
        }
        // The red dot may have been cached yesterday. Install the current release even
        // if a newer one was published between opening the menu and selecting Update.
        let lookup = local == nil ? check() : nil
        progress(local == nil ? .confirming : .preparing)
        installation = Task { [self] in
            do {
                var next = target
                if let lookup {
                    await lookup.value
                    guard let latest = latestConfirmed else {
                        installation = nil
                        installStatus = nil
                        refreshMenus()
                        present(.checkFailed, { [weak self] in self?.performUpdateAction() })
                        return
                    }
                    guard latest.isNewer(than: installed) else {
                        installation = nil
                        installStatus = nil
                        refreshMenus()
                        present(.current(installed.tag), {})
                        return
                    }
                    next = latest
                }
                try await install(next.tag, local, progress)
                recordUsage?(.update)
                quit()
            } catch {
                installation = nil
                installStatus = nil
                refreshMenus()
                present(.installFailed(.describing(error)), { [weak self] in self?.performUpdateAction() })
            }
        }
    }
}
