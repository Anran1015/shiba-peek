import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct RemoteApprovalTests {
    @Test func onlyRecognizesCodexHostTransports() {
        let prefix = ["/usr/bin/ssh", "-T", "-o", "BatchMode=yes"]
        let launch = "sh -c 'set -e; exec codex app-server proxy'"
        #expect(ConnectedCodexSSH.alias(arguments: prefix + ["devbox", launch]) == "devbox")
        #expect(ConnectedCodexSSH.alias(arguments: prefix + ["devbox", "sh", "-c", "exec codex app-server proxy"]) == "devbox")
        #expect(ConnectedCodexSSH.alias(arguments: prefix + ["-F", launch]) == nil)
        #expect(ConnectedCodexSSH.alias(arguments: prefix + ["devbox", "python3 -IBu -"]) == nil)
    }

    @Test func savedSelectionAndCodexMenu() throws {
        let key = "shiba-devbox-test-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: key))
        defer { preferences.removePersistentDomain(forName: key) }
        let model = PetModel(preferences: preferences)
        let panel = PetWindow(model: model)
        defer { panel.close() }
        let menu = panel.makePetMenu()
        let setting = try #require(menu.items.first { $0.title == L10n.text("Dev Box 审批…", "Dev Box approvals…") })
        #expect(setting.isHidden && model.devBoxAlias == nil)
        let source = try #require(menu.items.first?.view as? PetTaskSourceControl)
        for choice in [TaskSource.codex, .copilot, .off] {
            source.control.selectedSegment = try #require(TaskSource.allCases.firstIndex(of: choice))
            #expect(source.control.sendAction(source.control.action, to: source.control.target))
            #expect(setting.isHidden == (choice != .codex))
        }
        #expect(model.setDevBoxAlias(" box-1 "))
        #expect(!model.setDevBoxAlias("untrusted/path") && model.devBoxAlias == "box-1")
        #expect(PetModel(preferences: preferences).devBoxAlias == "box-1")
        #expect(model.setDevBoxAlias("") && PetModel(preferences: preferences).devBoxAlias == nil)
    }

    @Test func selectedConnectedHostOnlyAndImmediateWithdrawal() async throws {
        var inputs: [String:FileHandle] = [:]
        var children: [Process] = []
        var connected: Set<String> = ["devbox", "second"]
        var discoveries = 0
        let monitor = RemoteApprovalMonitor(discover: { discoveries += 1; return connected }, launch: { host in
            let child = Process(), input = Pipe(), output = Pipe()
            child.executableURL = URL(fileURLWithPath:"/bin/cat")
            child.standardInput = input; child.standardOutput = output
            try child.run(); inputs[host] = input.fileHandleForWriting; children.append(child)
            return (child,output)
        })
        defer { monitor.stop(); for input in inputs.values { try? input.close() } }
        let first = UUID().uuidString, second = UUID().uuidString
        let local = CodexThreadActivity(id:first, title:"Local projection", cwd:nil, status:.running,
                                       work:nil,turnStartedAt:nil,turnCompletedAt:nil,updatedAt:nil)
        func send(_ host: String, _ ids: [String]) throws {
            var bytes = try JSONSerialization.data(withJSONObject:ids.map { ["id":$0,"name":""] })
            bytes.append(10); try #require(inputs[host]).write(contentsOf:bytes)
        }
        func count() -> Int {
            PetTaskBadge(threads:monitor.merging([local]),connected:true,enabled:true,demo:nil).number
        }
        func until(_ condition: () -> Bool) async throws {
            for _ in 0..<120 {
                if condition() { return }
                try await Task.sleep(for:.milliseconds(20))
            }
            try #require(condition())
        }
        monitor.refresh()
        #expect(discoveries == 0 && children.isEmpty && monitor.merging([local]) == [local])
        monitor.selectHost("offline"); monitor.refresh()
        #expect(children.isEmpty)
        monitor.selectHost("devbox"); monitor.refresh()
        #expect(inputs["second"] == nil && children.count == 1)
        try send("devbox", [first, first]); try await until { monitor.readyHosts == 1 && count() == 1 }
        let row = try #require(monitor.merging([local]).first(where: { $0.id == first }))
        #expect(row.title == "devbox")
        let url = try #require(TaskSource.codex.sessionURL(first, hostID: row.hostID))
        #expect(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first?.value == "remote-ssh-discovered:devbox")
        monitor.selectHost("second")
        #expect(monitor.readyHosts == 0 && monitor.merging([local]) == [local])
        monitor.refresh(); try send("second", [second]); try await until { count() == 1 }
        try send("second", []); try await until { count() == 0 }
        try send("second", [second]); try await until { count() == 1 }
        connected.remove("second")
        monitor.refresh(at: ProcessInfo.processInfo.systemUptime + 4)
        #expect(monitor.readyHosts == 0 && count() == 0 && monitor.merging([local]) == [local])
        monitor.selectHost(nil); monitor.refresh()
        try await until { children.allSatisfy { !$0.isRunning } }
        #expect(children.count == 2)
    }
}
