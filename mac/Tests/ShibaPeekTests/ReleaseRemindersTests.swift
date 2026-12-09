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

    @Test func optInOnceAcrossMenusAndRelaunch() async throws {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        var calls = 0, opened: [URL] = []
        var tag = "v0.7.10"
        func instance(_ version: String = "0.7.9") -> ReleaseReminders {
            ReleaseReminders(defaults: defaults, version: version, fetch: {
                calls += 1
                return PetRelease(tag: tag)
            }, openPage: { opened.append($0) })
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
        let pin = try #require(relaunched.badge)
        #expect(pin.tag == "v0.7.10")
        relaunched.dismiss(pin)
        #expect(relaunched.badge == nil && relaunched.available == pin)
        #expect(instance().badge == nil && opened.count == 1)
        tag = "v0.7.9"
        await relaunched.check()?.value
        tag = "v0.8.0"
        await relaunched.check()?.value
        #expect(relaunched.badge?.tag == "v0.8.0")
        relaunched.dismiss(pin)
        #expect(relaunched.badge?.tag == "v0.8.0")
        #expect(instance("0.8.0").available == nil)
        relaunched.setEnabled(false)
        first.setEnabled(false)
        #expect(!instance().enabled && instance().available == nil)
    }

    @Test func lateResponseAfterOptOutAndErrorsStaySilent() async {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        var continuation: CheckedContinuation<PetRelease?, Error>?
        let checker = ReleaseReminders(defaults: defaults, version: "0.7.9", fetch: {
            try await withCheckedThrowingContinuation { continuation = $0 }
        })
        let first = checker.setEnabled(true)
        while continuation == nil { await Task.yield() }
        checker.setEnabled(false)
        continuation?.resume(returning: PetRelease(tag: "v0.8.0"))
        continuation = nil
        await first?.value
        #expect(checker.badge == nil && checker.available == nil)
        let retry = checker.setEnabled(true)
        while continuation == nil { await Task.yield() }
        continuation?.resume(throwing: URLError(.notConnectedToInternet))
        await retry?.value
        #expect(checker.badge == nil && checker.available == nil)
        checker.setEnabled(false)
    }

    @Test func oneClickOnThePortraitPinKeepsDogAndTaskCardInPlace() async throws {
        _ = NSApplication.shared
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let checker = ReleaseReminders(defaults: defaults, version: "0.7.12", fetch: { PetRelease(tag: "v0.7.13") })
        await checker.setEnabled(true)?.value
        let model = PetModel(preferences: nil, taskStatusEnabled: true)
        let window = PetWindow(model: model, releaseReminders: checker)
        defer { window.close() }
        model.stayOnDesktop()
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(450))
        let rect = model.releaseStarRect, original = model.presentation
        let point = CGPoint(x: rect.midX + 8, y: rect.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with:type, location:point, modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber,
                context:nil, eventNumber:1, clickCount:1, pressure:type == .leftMouseDown ? 1 : 0))
            window.sendEvent(event)
        }
        #expect(checker.badge == nil && checker.available != nil)
        #expect(model.presentation == original && !model.showPanel)
    }

    @Test func dockedStarKeepsItsHitTargetAndDoesNotOpenTasks() async throws {
        let (defaults, name) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let checker = ReleaseReminders(defaults: defaults, version: "0.7.10", fetch: { PetRelease(tag: "v0.7.11") })
        await checker.setEnabled(true)?.value
        let model = PetModel(preferences: nil)
        let window = PetWindow(model: model, releaseReminders: checker)
        defer { window.close() }
        for edge in [PetModel.Edge.left, .right] {
            model.dock(edge)
            let resting = model.releaseStarRect
            let point = CGPoint(x: resting.midX, y: resting.midY)
            window.updatePointer(at: point, time: 1)
            window.updatePointer(at: point, time: 2)
            #expect(!window.ignoresMouseEvents && !model.showPanel)
            #expect(model.releaseStarRect.contains(point))
        }
        checker.setEnabled(false)
        #expect(checker.badge == nil)
    }
}
