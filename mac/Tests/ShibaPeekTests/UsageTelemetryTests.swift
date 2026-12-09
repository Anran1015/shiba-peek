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
        func choose(_ title: String) throws {
            let menu = pet.makePetMenu(), item = try #require(menu.item(withTitle: title))
            menu.performActionForItem(at: menu.index(of: item))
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
        try choose("找自由")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try choose("趴下休息")
        try choose("匿名使用统计")
        try #require(usage.enabled)
        try choose("找自由"); try choose("找自由")
        try choose("打个盹"); try choose("打个盹")
        model.openTasks(); model.openTasks(); model.closeTasks()
        try choose("接球")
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
        try choose("自己玩球")
        _ = try await readyGame()
        try choose("自己玩球"); try choose("趴下休息")
        try choose("一边儿去")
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
        try choose("打个盹") // Queued but never sent before withdrawal.
        try choose("匿名使用统计")
        try choose("找自由"); usage.heartbeat(); await usage.waitForUpload()
        usage = client(file, address); model.usage = usage
        #expect(!usage.enabled)
        try choose("匿名使用统计"); await usage.waitForUpload()
        try choose("趴下休息"); try choose("找自由")
        usage.heartbeat(); await usage.waitForUpload()
        let idle = client(root.appendingPathComponent("mac-idle.json"), address)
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
