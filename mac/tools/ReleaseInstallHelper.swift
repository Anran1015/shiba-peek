// Standalone helper copied from the running, signed bundle before that bundle exits.
import AppKit
import Darwin

private struct InstallFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private func canonical(_ path: String) -> String? {
    guard let resolved = realpath(path, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
}

private func metadata(_ url: URL, directory: Bool) throws -> stat {
    var info = stat()
    guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == (directory ? S_IFDIR : S_IFREG),
          canonical(url.path) == url.path else {
        throw InstallFailure("更新路径已变更。")
    }
    return info
}

private func swap(_ a: URL, _ b: URL) throws {
    guard renameatx_np(AT_FDCWD, a.path, AT_FDCWD, b.path, UInt32(RENAME_SWAP)) == 0 else {
        throw InstallFailure("无法原位替换桌宠（系统错误 \(errno)）。")
    }
}

@MainActor private func launch(_ app: URL, restored: Bool = false) async throws {
    let config = NSWorkspace.OpenConfiguration()
    config.createsNewApplicationInstance = true
    config.activates = false
    if restored { config.arguments = ["--shiba-update-rolled-back"] }
    let running = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
    guard running.bundleURL.flatMap({ canonical($0.path) }) == app.path else {
        throw InstallFailure("系统未在原位置打开桌宠。")
    }
    try await Task.sleep(nanoseconds: 2_000_000_000)
    guard !running.isTerminated, kill(running.processIdentifier, 0) == 0 else {
        throw InstallFailure("桌宠启动后意外退出。")
    }
}

private func finish(_ args: [String]) async throws {
    guard args.count == 7, let pid = pid_t(args[1]), pid > 1,
          let original = UInt64(args[5]), let incoming = UInt64(args[6]) else {
        throw InstallFailure("更新参数无效。")
    }
    let target = URL(fileURLWithPath: args[2], isDirectory: true)
    let candidate = URL(fileURLWithPath: args[3], isDirectory: true)
    let stage = URL(fileURLWithPath: args[4], isDirectory: true)
    let prefix = ".shiba-update-"
    let stageInfo = try metadata(stage, directory: true)
    guard target.pathExtension == "app", stageInfo.st_uid == geteuid(), stageInfo.st_mode & 0o777 == 0o700,
          stage.deletingLastPathComponent().path == target.deletingLastPathComponent().path,
          stage.lastPathComponent.hasPrefix(prefix), UUID(uuidString: String(stage.lastPathComponent.dropFirst(prefix.count))) != nil,
          candidate.path == stage.appendingPathComponent("expanded/Shiba Peek.app").path,
          try metadata(target, directory: true).st_ino == original,
          try metadata(candidate, directory: true).st_ino == incoming else {
        throw InstallFailure("更新目标已变更。")
    }
    var canClean = true
    defer { if canClean { try? FileManager.default.removeItem(at: stage) } }
    for _ in 0..<600 {
        if kill(pid, 0) != 0 && errno == ESRCH { break }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    guard kill(pid, 0) != 0 && errno == ESRCH else { throw InstallFailure("桌宠仍在运行，已取消更新。") }
    guard try metadata(target, directory: true).st_ino == original,
          try metadata(candidate, directory: true).st_ino == incoming else { throw InstallFailure("等待桌宠退出时更新路径已变更。") }

    var swapped = false
    do {
        try swap(target, candidate)
        swapped = true
        // The old, complete app now occupies the candidate's private staging path.
        try await launch(target)
    } catch {
        if swapped {
            // Preserve the backup for recovery if the filesystem no longer permits rollback.
            canClean = false
            guard try metadata(target, directory: true).st_ino == incoming,
                  try metadata(candidate, directory: true).st_ino == original else { throw error }
            try swap(target, candidate)
            canClean = true
        }
        try await launch(target, restored: true)
        throw error
    }
}

do { try await finish(CommandLine.arguments) }
catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(EXIT_FAILURE)
}
