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

    @Test func optInOnceAcrossMenusAndRelaunch() async throws {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        var calls = 0, notices: [String] = [], opened: [URL] = []
        var tag = "v0.7.10"
        func instance(_ version: String = "0.7.9") -> ReleaseReminders {
            ReleaseReminders(defaults: defaults, version: version, fetch: {
                calls += 1
                return PetRelease(tag: tag)
            }, announce: { notices.append($0.tag); return true }, openPage: { opened.append($0) })
        }
        let first = instance()
        #expect(first.start() == nil && calls == 0)
        let window = PetWindow(model: PetModel(preferences: nil), releaseReminders: first)
        defer { window.close() }
        let contextMenu = window.makePetMenu()
        let statusMenu = NSMenu()
        first.addItems(to: statusMenu)
        let toggle = try #require(contextMenu.item(withTitle: "提醒我有新版本"))
        #expect(toggle.state == .off)
        contextMenu.performActionForItem(at: contextMenu.index(of: toggle))
        await first.check()?.value
        first.refresh(in: statusMenu)
        #expect(statusMenu.item(withTitle: "提醒我有新版本")?.state == .on)
        let link = try #require(statusMenu.item(withTitle: "查看新版 v0.7.10"))
        #expect(!link.isHidden && opened.isEmpty)
        statusMenu.performActionForItem(at: statusMenu.index(of: link))
        #expect(opened.map(\.absoluteString) == ["https://github.com/Anran1015/shiba-peek/releases/tag/v0.7.10"])
        let relaunched = instance()
        #expect(relaunched.enabled)
        #expect(relaunched.start() == nil && calls == 1)
        await relaunched.check()?.value
        #expect(notices == ["v0.7.10"])
        tag = "v0.7.9"
        await relaunched.check()?.value
        tag = "v0.8.0"
        await relaunched.check()?.value
        #expect(notices == ["v0.7.10", "v0.8.0"])
        #expect(instance("0.8.0").available == nil)
        relaunched.setEnabled(false)
        first.setEnabled(false)
        #expect(!instance().enabled && instance().available == nil)
    }

    @Test func lateResponseAfterOptOutAndErrorsStaySilent() async {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        var continuation: CheckedContinuation<PetRelease?, Error>?
        var notices = 0
        let checker = ReleaseReminders(defaults: defaults, version: "0.7.9", fetch: {
            try await withCheckedThrowingContinuation { continuation = $0 }
        }, announce: { _ in notices += 1; return true })
        let first = checker.setEnabled(true)
        while continuation == nil { await Task.yield() }
        checker.setEnabled(false)
        continuation?.resume(returning: PetRelease(tag: "v0.8.0"))
        continuation = nil
        await first?.value
        #expect(notices == 0 && checker.available == nil)
        let retry = checker.setEnabled(true)
        while continuation == nil { await Task.yield() }
        continuation?.resume(throwing: URLError(.notConnectedToInternet))
        await retry?.value
        #expect(notices == 0 && checker.available == nil)
        checker.setEnabled(false)
    }

    @Test func failedPresentationCanRetry() async {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        var displayed = false
        let checker = ReleaseReminders(defaults: defaults, version: "0.7.10", fetch: { PetRelease(tag: "v0.7.11") },
                                       announce: { _ in displayed })
        await checker.setEnabled(true)?.value
        #expect(checker.available == nil)
        displayed = true
        await checker.check()?.value
        #expect(checker.available?.tag == "v0.7.11")
        checker.setEnabled(false)
    }
}
