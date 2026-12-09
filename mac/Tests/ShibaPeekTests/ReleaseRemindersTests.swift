import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct ReleaseRemindersTests {
    private func isolatedDefaults() -> (UserDefaults, String) {
        let name = "shiba-release-test-" + UUID().uuidString
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test func acceptsOnlyAReadyMacAssetAndStableNumericTag() throws {
        #expect(PetRelease.installedVersion.flatMap { PetRelease(tag: "v" + $0) } != nil)
        func response(_ tag: String, draft: Bool = false, preview: Bool = false,
                      asset: String = "Shiba-Peek-Mac.zip", state: String = "uploaded") throws -> PetRelease? {
            let json: [String: Any] = ["tag_name": tag, "draft": draft, "prerelease": preview,
                                       "published_at": "2026-12-03T10:00:00Z",
                                       "assets": [["name": asset, "state": state, "size": 50]], "html_url": "https://example.org"]
            return PetRelease.published(in: try JSONSerialization.data(withJSONObject: json))
        }
        let release = try #require(try response("v0.7.10"))
        let old = try #require(PetRelease(tag: "v0.7.9"))
        #expect(release.isNewer(than: old))
        #expect(!old.isNewer(than: release))
        #expect(release.page.absoluteString == "https://github.com/Anran1015/shiba-peek/releases/tag/v0.7.10")
        for tag in ["v0.7.11-beta.1", "0.7.10", "v1.2", "v+1.2.3", "v1.2.03", "v1..2", "v-1.0.0", "v1.2.3/else"] {
            #expect(try response(tag) == nil)
        }
        #expect(try response("v1.0.0", draft: true) == nil)
        #expect(try response("v1.0.0", preview: true) == nil)
        #expect(try response("v1.0.0", asset: "Shiba-Peek-Windows.zip") == nil)
        #expect(try response("v1.0.0", state: "open") == nil)
        #expect(PetRelease.published(in: Data()) == nil)
    }

    @Test func automaticChecksAndMenuReadStateSurviveRelaunch() async throws {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: "releaseRemindersEnabled") // A previously opted-out install.
        var calls = 0, tag = "v0.7.13", links = [URL]()
        var canOpen = false
        func instance() -> ReleaseReminders {
            ReleaseReminders(defaults: defaults, version: "0.7.12", fetch: {
                calls += 1
                return PetRelease(tag: tag)
            }, openPage: { url in links.append(url); return canOpen })
        }
        let checker = instance(), first = NSMenu(), second = NSMenu()
        checker.addItems(to: first); checker.addItems(to: second)
        let row = try #require(first.items.first)
        #expect(first.items.count == 1 && row.title == "版本更新" && row.image == nil)
        await checker.start()?.value
        #expect(calls == 1 && row.title == "查看新版 v0.7.13" && row.image != nil && row.state == .off)
        let restart = instance(), restoredMenu = NSMenu()
        restart.addItems(to: restoredMenu)
        #expect(restart.start() == nil && restoredMenu.items.first?.image != nil)
        first.performActionForItem(at: 0)
        #expect(row.image != nil)
        canOpen = true
        second.performActionForItem(at: 0)
        #expect(links.last?.lastPathComponent == "v0.7.13" && row.image == nil && row.title == "查看新版 v0.7.13")
        let readMenu = NSMenu(); instance().addItems(to: readMenu)
        #expect(readMenu.items.first?.image == nil)
        tag = "v0.7.14"; await checker.check()?.value
        #expect(row.image != nil && row.title == "查看新版 v0.7.14")
    }

    @Test func previewStaysInMenusAndNeverAcknowledgesARealRelease() throws {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        var opened: URL?
        let checker = ReleaseReminders(defaults: defaults, version: "0.7.12", interactivePreview: true,
                                      openPage: { opened = $0; return true })
        let pet = PetWindow(model: PetModel(preferences: nil), releaseReminders: checker)
        defer { pet.close() }
        let context = pet.makePetMenu(), status = NSMenu()
        checker.addItems(to: status)
        let row = try #require(context.item(withTitle: "查看新版（预览）"))
        #expect(row.image != nil && context.item(withTitle: "提醒我有新版本") == nil)
        context.performActionForItem(at: context.index(of: row))
        #expect(row.image == nil && status.items.first?.image == nil && row.title == "版本更新")
        #expect(opened?.absoluteString == "https://github.com/Anran1015/shiba-peek/releases")
        #expect(defaults.string(forKey: "lastDismissedRelease") == nil && checker.available == nil)
    }

    @Test func offlineCheckDoesNotMarkAnUpdateOrLoop() async {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let checker = ReleaseReminders(defaults: defaults, version: "0.7.12", fetch: { throw URLError(.notConnectedToInternet) })
        await checker.start()?.value
        #expect(checker.available == nil && checker.start() == nil && defaults.object(forKey: "lastReleaseCheck") != nil)
    }
}
