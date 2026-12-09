import Foundation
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

    @Test func pendingSnapshotsDriveBadgeAndClearIndependently() async throws {
        var inputs: [String:FileHandle] = [:]
        var children: [Process] = []
        let monitor = RemoteApprovalMonitor(discover: { ["devbox", "second"] }, launch: { host in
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
        try send("devbox",[first,first]); try send("second",[second])
        try await until { monitor.readyHosts == 2 && count() == 2 }
        let row = try #require(monitor.merging([local]).first(where: { $0.id == first }))
        #expect(row.title == "devbox")
        let url = try #require(TaskSource.codex.sessionURL(first, hostID:row.hostID))
        #expect(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first?.value == "remote-ssh-discovered:devbox")
        try send("devbox",[])
        try await until { count() == 1 }
        #expect(monitor.merging([local]).contains(local))
        try send("second",[]); try await until { count() == 0 }
        try send("second",[second]); try await until { count() == 1 }
        // Losing a host clears its snapshot; disabling the source cancels all observers.
        try inputs["second"]?.close(); try await until { monitor.readyHosts == 1 && count() == 0 }
        monitor.stop(); try await until { children.allSatisfy { !$0.isRunning } }
        #expect(monitor.readyHosts == 0)
        // Rediscovering the same host starts with a fresh current state.
        monitor.refresh(); try send("devbox",[]); try await until { monitor.readyHosts == 1 }
        #expect(count() == 0)
    }
}
