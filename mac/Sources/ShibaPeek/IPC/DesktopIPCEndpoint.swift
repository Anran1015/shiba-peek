import Foundation

enum DesktopIPCEndpoint {
    static func socketPath(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String {
        homeDirectory
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("ipc", isDirectory: true)
            .appendingPathComponent("ipc.sock", isDirectory: false)
            .path
    }
}
