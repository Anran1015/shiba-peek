import Foundation
import Testing
@testable import ShibaPeek

struct DesktopIPCEndpointTests {
    @Test func usesCodexIPCPathInsideHomeDirectory() {
        let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)

        #expect(
            DesktopIPCEndpoint.socketPath(homeDirectory: home)
                == "/Users/example/.codex/ipc/ipc.sock"
        )
    }
}
