import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct UsageTelemetryTests {
    // The local E2E runner supplies an isolated store, clock, and loopback receiver.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SHIBA_USAGE_FIXTURE"] != nil))
    func syntheticUsageReport() async throws {
        let env = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: try #require(env["SHIBA_USAGE_FIXTURE"]))
        let file = root.appendingPathComponent("mac.json")
        let address = try #require(env["SHIBA_USAGE_RECEIVER"])
        let midnight = Date(timeIntervalSince1970: try #require(Double(env["SHIBA_USAGE_MIDNIGHT"] ?? "")))
        var now = midnight.addingTimeInterval(-1)
        func client(_ file: URL, _ address: String?) -> UsageTelemetry {
            UsageTelemetry(file: file, address: address, now: { now })
        }
        _ = NSApplication.shared
        let model = PetModel(preferences: nil, taskStatusEnabled: true)
        model.connected = true
        model.reduceMotion = false
        let pet = PetWindow(model: model)
        pet.orderFrontRegardless()
        defer { pet.fetchGame?.close(); pet.close() }
        func choose(_ mode: PetMode) throws {
            let menu = pet.makePetMenu()
            let group = try #require(menu.items.compactMap { $0.view as? PetModeControl }.first)
            group.button(for: mode).performClick(nil)
        }
        func toggleUsage() {
            let item = pet.makeUsageSetting()
            NSApp.sendAction(item.action!, to: item.target, from: item)
        }
        func readyGame() async throws -> FetchGameWindow {
            let game = try #require(pet.fetchGame)
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            while !game.ready && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            try #require(game.ready)
            return game
        }
        var usage = client(file, env["SHIBA_USAGE_OFFLINE"])
        model.usage = usage
        usage.heartbeat()
        try choose(.wander)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try choose(.rest)
        toggleUsage()
        try #require(usage.enabled)
        model.startHeadPat(showHand: false)
        model.cancelHeadPat()
        let coatRow = PetCoatControl(model: model)
        for coat in [PetCoat.white, .white, .golden] {
            coatRow.control.selectedSegment = try #require(PetCoat.allCases.firstIndex(of: coat))
            coatRow.control.sendAction(coatRow.control.action, to: coatRow.control.target)
        }
        // Live resize uses intermediate values. The control commits only the released value.
        model.resize(to: 1.65); model.resize(to: 1.875); model.commitSize()
        model.resize(to: 2); model.resize(to: 1.875); model.commitSize()
        let sourceRow = PetTaskSourceControl(model: model)
        for source in [TaskSource.copilot, .copilot, .codex] {
            sourceRow.control.selectedSegment = try #require(TaskSource.allCases.firstIndex(of: source))
            sourceRow.control.sendAction(sourceRow.control.action, to: sourceRow.control.target)
        }
        let remote = CodexThreadActivity(id: UUID().uuidString, title: "private fixture title", cwd: nil,
            status: .awaitingFeedback, work: nil, turnStartedAt: nil, turnCompletedAt: nil, updatedAt: nil,
            hostID: "remote-ssh-discovered:private-fixture-host")
        model.openThread(remote, openCodex: { _ in false })
        model.openThread(remote, openCodex: { $0.query != nil })
        model.demonstrate(.attention); model.demonstrate(.attention); model.demonstrate(nil)
        try choose(.wander); try choose(.wander)
        try choose(.nap); try choose(.nap)
        model.openTasks(); model.openTasks(); model.dismissTasks()
        try choose(.fetch)
        let game = try await readyGame()
        // Cancel at the resting ball, launch once, then attempt a second launch mid-flight.
        _ = try await game.webView.evaluateJavaScript("""
            (()=>{const p=shibaDesktop.toScreen(ballRest), d=shibaDesktop.toScreen({x:home.x+210,y:home.y});
                shibaDesktop.beginBall(p.x,p.y);shibaDesktop.toss(p.x,p.y);
                shibaDesktop.beginBall(p.x,p.y);shibaDesktop.toss(d.x,d.y);shibaDesktop.toss(d.x,d.y);})()
            """)
        // Wait for WebKit to deliver all game messages before closing the session.
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !game.playing && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(game.playing)
        try choose(.solo)
        _ = try await readyGame()
        try choose(.solo); try choose(.rest)
        try choose(.edge)
        model.openDockedTaskCard(); model.openDockedTaskCard(); model.closeTasks()
        model.stayOnDesktop(); model.touchPet(at: 100)
        model.advanceNap(at: 280); model.advanceNap(at: 281)
        model.reduceMotion = true
        model.touchPet(); model.advanceNap(at: ProcessInfo.processInfo.systemUptime)
        model.reduceMotion = false
        model.soloIdle = SoloIdleClock { 145 }
        let t = ProcessInfo.processInfo.systemUptime
        pet.advanceSoloIdle(at: t); pet.advanceSoloIdle(at: t+145)
        _ = try await readyGame()
        pet.fetchGame?.close()

        usage.heartbeat(); await usage.waitForUpload()

        // Restart with networking available. The runner loses the first acknowledgement.
        usage = client(file, address); model.usage = usage
        usage.heartbeat(); await usage.waitForUpload()
        usage.heartbeat(); await usage.waitForUpload()
        try choose(.nap) // Queued but never sent before withdrawal.
        toggleUsage()
        try choose(.wander); usage.heartbeat(); await usage.waitForUpload()
        usage = client(file, address); model.usage = usage
        #expect(!usage.enabled)
        toggleUsage(); await usage.waitForUpload()
        try choose(.rest); try choose(.wander)
        usage.heartbeat(); await usage.waitForUpload()
        let idle = client(root.appendingPathComponent("mac-idle.json"), address)
        idle.appearance = { ("black", 120) }
        try idle.setEnabled(true); await idle.waitForUpload()
        idle.record(.automaticNap); idle.heartbeat(); await idle.waitForUpload()
        now = midnight.addingTimeInterval(1)
        usage.heartbeat(); await usage.waitForUpload()
        usage.heartbeat(); await usage.waitForUpload()

        let held = client(root.appendingPathComponent("mac-held.json"), address.replacingOccurrences(of: "/v1/daily", with: "/hold"))
        try held.setEnabled(true)
        let stop = ContinuousClock.now.advanced(by: .seconds(5))
        let started = root.appendingPathComponent("mac.started").path
        while !FileManager.default.fileExists(atPath: started) && ContinuousClock.now < stop {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(FileManager.default.fileExists(atPath: started))
        held.record(.card)
        try held.setEnabled(false)
        held.record(.nap); held.heartbeat()
        try Data().write(to: root.appendingPathComponent("mac.cancelled"))
    }
}
