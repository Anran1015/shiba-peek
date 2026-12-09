import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct ReleaseRemindersTests {
    private func isolatedDefaults() -> (UserDefaults, String) {
        _ = NSApplication.shared  // Dispatch NSMenu actions even when this suite runs on its own.
        let name = "shiba-release-test-" + UUID().uuidString
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test func acceptsOnlyAReadyMacAssetAndStableNumericTag() throws {
        #expect(PetRelease.installedVersion.flatMap { PetRelease(tag: "v" + $0) } != nil)
        func response(_ tag: String, draft: Bool = false, preview: Bool = false,
                      asset: String = "Shiba-Peek-Mac.zip", state: String = "uploaded", manifest: Bool = true) throws -> PetRelease? {
            let json: [String: Any] = ["tag_name": tag, "draft": draft, "prerelease": preview,
                                       "published_at": "2026-12-03T10:00:00Z",
                                       "assets": [["name": asset, "state": state, "size": 50]] + (manifest ? [["name": "SHA256SUMS.txt", "state": "uploaded", "size": 40]] : []), "html_url": "https://example.org"]
            return PetRelease.published(in: try JSONSerialization.data(withJSONObject: json))
        }
        let release = try #require(try response("v0.7.10"))
        let old = try #require(PetRelease(tag: "v0.7.9"))
        #expect(release.isNewer(than: old))
        #expect(!old.isNewer(than: release))
        #expect(try response("v1.0.0", manifest: false) == nil)
        #expect(PetRelease.tagFromRedirect("https://github.com/Anran1015/shiba-peek/releases/tag/v0.7.10") == release)
        #expect(PetRelease.tagFromRedirect("https://github.com/else/shiba-peek/releases/tag/v0.7.10") == nil)
        #expect(PetRelease.tagFromRedirect("https://github.com/Anran1015/shiba-peek/releases/tag/v0.7.10?other") == nil)
        for tag in ["v0.7.11-beta.1", "0.7.10", "v1.2", "v+1.2.3", "v1.2.03", "v1..2", "v-1.0.0", "v1.2.3/else"] {
            #expect(try response(tag) == nil)
        }
        #expect(try response("v1.0.0", draft: true) == nil)
        #expect(try response("v1.0.0", preview: true) == nil)
        #expect(try response("v1.0.0", asset: "Shiba-Peek-Windows.zip") == nil)
        #expect(try response("v1.0.0", state: "open") == nil)
        #expect(PetRelease.published(in: Data()) == nil)
    }

    @Test func manualCheckBypassesDailyScheduleAndShowsResults() async throws {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Date(), forKey: "lastReleaseCheck")
        defaults.set(false, forKey: "releaseRemindersEnabled")
        var calls = 0, tag: String? = "v0.7.12"
        var notices: [UpdateFeedback] = []
        let checker = ReleaseReminders(defaults: defaults, version: "0.7.12", fetch: {
            calls += 1
            return tag.flatMap(PetRelease.init(tag:))
        }, present: { state, _ in notices.append(state) })
        let first = NSMenu(), second = NSMenu()
        checker.addItems(to: first); checker.addItems(to: second)
        let row = try #require(first.items.first)
        #expect(row.title == L10n.text("检查更新", "Check for updates") && row.offStateImage != nil && row.accessibilityLabel() == L10n.text("检查更新", "Check for updates") && checker.start() == nil)
        let idleGutter = row.offStateImage
        first.performActionForItem(at: 0)
        #expect(row.title == L10n.text("正在检查更新…", "Checking for updates…") && !row.isEnabled)
        await checker.check()?.value
        #expect(calls == 1 && notices == [.checking, .current("v0.7.12")])
        #expect(row.title == L10n.text("检查更新", "Check for updates") && row.isEnabled)
        tag = nil
        await checker.check(manually: true)?.value
        #expect(calls == 2 && notices.last == .checkFailed && row.title == L10n.text("检查更新", "Check for updates"))
        tag = "v0.7.13"
        await checker.check(manually: true)?.value
        #expect(notices.last == .found("v0.7.13") && row.title == L10n.text("更新到 v0.7.13", "Update to v0.7.13") && row.offStateImage != nil)
        #expect(row.offStateImage !== idleGutter && row.offStateImage?.size == idleGutter?.size)
        #expect(second.items.first?.title == row.title && second.items.first?.offStateImage === row.offStateImage)
    }

    @Test func automaticAndManualChecksCoalesceAndOfflineIsSilent() async {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        var calls = 0, notices: [UpdateFeedback] = []
        let checker = ReleaseReminders(defaults: defaults, version: "0.7.12", fetch: {
            calls += 1; throw URLError(.notConnectedToInternet)
        }, present: { state, _ in notices.append(state) })
        await checker.start()?.value
        #expect(calls == 1 && notices.isEmpty && checker.start() == nil)
        let task = checker.check()
        checker.check(manually: true)
        await task?.value
        #expect(calls == 2 && notices == [.checking, .checkFailed])
    }

    @Test func directInstallRetainsDotOnFailureAndRetriesWithoutDuplicateWork() async throws {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("v0.7.13", forKey: "lastAnnouncedRelease")
        defaults.set("v0.7.13", forKey: "lastDismissedRelease")  // The old release-page click.
        var attempts = 0, restarts = 0, notices: [UpdateFeedback] = []
        let checker = ReleaseReminders(defaults: defaults, version: "0.7.12", fetch: { PetRelease(tag: "v0.7.14") }, install: { tag, preview, report in
            #expect(tag == "v0.7.14" && preview == nil)
            attempts += 1
            report(.verifying)
            if attempts == 1 { throw URLError(.cannotDecodeContentData) }
        }, present: { state, _ in notices.append(state) }, quit: { restarts += 1 })
        var usage: [UsageAction] = []
        checker.recordUsage = { usage.append($0) }
        let m = NSMenu(); checker.addItems(to: m)
        let row = try #require(m.items.first)
        #expect(row.title == L10n.text("更新到 v0.7.13", "Update to v0.7.13") && row.offStateImage != nil)
        m.performActionForItem(at: 0)
        checker.performUpdateAction()
        await checker.installation?.value
        #expect(attempts == 1 && restarts == 0 && row.isEnabled && row.offStateImage != nil)
        #expect(notices.contains(.installing(.verifying)))
        checker.performUpdateAction(); await checker.installation?.value
        #expect(attempts == 2 && restarts == 1)
        #expect(usage == [.update])
        let restarted = ReleaseReminders(defaults: defaults, version: "0.7.14")
        let post = NSMenu(); restarted.addItems(to: post)
        #expect(post.items.first?.accessibilityLabel() == L10n.text("检查更新", "Check for updates") && post.items.first?.title == L10n.text("检查更新", "Check for updates"))
    }

    @Test func isolatedPreviewUsesPinnedPackageAndBothNativeMenus() async throws {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let sha = String(repeating: "a", count: 64)
        let preview = try #require(ReleaseReminders.localPreview(arguments: ["ShibaPeek", "--preview-update-directory", "/tmp/private-preview", "--preview-update-sha256", sha]))
        #expect(ReleaseReminders.localPreview(arguments: ["--preview-update-directory", "/tmp/private-preview"]) == nil)
        var requested = false
        let checker = ReleaseReminders(defaults: defaults, version: "0.7.12", preview: preview, install: { tag, source, _ in
            requested = tag == "v0.7.12" && source?.expectedSHA256 == sha
        }, present: { _, _ in }, quit: {})
        let pet = PetWindow(model: PetModel(preferences: nil), releaseReminders: checker)
        defer { pet.close() }
        let context = pet.makePetMenu(), status = NSMenu(); checker.addItems(to: status)
        let row = try #require(context.item(withTitle: L10n.text("安装本机预览更新", "Install local preview update")))
        let statusRow = try #require(status.items.first)
        for update in [row, statusRow] {
            #expect(update.image == nil && update.indentationLevel == 0)
            #expect(update.state == .off && update.offStateImage != nil)
        }
        context.performActionForItem(at: context.index(of: row)); await checker.installation?.value
        #expect(requested && defaults.string(forKey: "lastAnnouncedRelease") == nil)
    }
}
