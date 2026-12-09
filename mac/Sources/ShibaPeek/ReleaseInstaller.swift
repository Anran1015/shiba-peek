import CoreServices
import CryptoKit
import Foundation
import Security

private struct UpdateFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Only public GitHub release assets may redirect, and only to GitHub's HTTPS release CDN.
private final class ReleaseTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let source: URL
    let limit: Int64

    init(_ source: URL, limit: Int64) { self.source = source; self.limit = limit }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(ReleaseInstaller.accepts(request.url, from: source) ? request : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > limit || totalBytesExpectedToWrite > limit { downloadTask.cancel() }
    }
}

struct ReleaseInstaller {
    struct Preview {
        let directory: URL
        let expectedSHA256: String
    }
    static let zipName = "Shiba-Peek-Mac.zip"
    static let sumsName = "SHA256SUMS.txt"
    private static let officialID = "local.anran.shibapeek"
    static let zipLimit = 128 * 1024 * 1024
    private let files = FileManager.default
    private let runningBundle: URL

    init(runningBundle: URL = Bundle.main.bundleURL) { self.runningBundle = runningBundle }

    static func accepts(_ redirect: URL?, from source: URL) -> Bool {
        guard let redirect, redirect.scheme == "https", redirect.user == nil, redirect.password == nil,
              redirect.port == nil || redirect.port == 443 else { return false }
        if redirect == source { return true }
        return ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(redirect.host?.lowercased() ?? "")
    }

    static func expectedHash(in data: Data) throws -> String {
        guard let text = String(data: data, encoding: .utf8) else { throw UpdateFailure("无法读取更新校验文件。") }
        let matches = text.components(separatedBy: .newlines).compactMap { line -> String? in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count == 2, fields[1] == zipName || fields[1] == "*" + zipName else { return nil }
            return fields[0].lowercased()
        }
        guard matches.count == 1, matches[0].utf8.count == 64,
              matches[0].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw UpdateFailure("校验文件中的 Mac 安装包记录无效。")
        }
        return matches[0]
    }

    private func localItem(_ url: URL, kind: mode_t) throws -> stat {
        var info = stat()
        guard let resolved = realpath(url.path, nil) else { throw UpdateFailure("无法安全访问 \(url.lastPathComponent)。") }
        defer { free(resolved) }
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == kind,
              String(cString: resolved) == url.path else {
            throw UpdateFailure("无法安全访问 \(url.lastPathComponent)。")
        }
        return info
    }

    // Darwin exposes /var and /tmp as aliases of /private. All paths after this point must be literal.
    private func localURL(_ url: URL) throws -> URL {
        guard url.isFileURL, !url.pathComponents.contains("..") else { throw UpdateFailure("更新位置无效。") }
        let path = url.path
        if path.hasPrefix("/var/") || path.hasPrefix("/tmp/") { return URL(fileURLWithPath: "/private" + path) }
        return URL(fileURLWithPath: path)
    }

    private func fetch(_ name: String, tag: String, into stage: URL, preview: Preview?, limit: Int) async throws -> URL {
        let dest = stage.appendingPathComponent(name)
        if let preview {
            let directory = try localURL(preview.directory)
            let info = try localItem(directory, kind: S_IFDIR)
            guard info.st_uid == geteuid(), info.st_mode & 0o022 == 0 else { throw UpdateFailure("预览目录必须由当前用户独占写入。") }
            let source = directory.appendingPathComponent(name)
            let record = try localItem(source, kind: S_IFREG)
            guard record.st_size > 0, record.st_size <= limit else { throw UpdateFailure("预览文件大小无效。") }
            try files.copyItem(at: source, to: dest)
        } else {
            let source = URL(string: "https://github.com/Anran1015/shiba-peek/releases/download/\(tag)/\(name)")!
            let rules = ReleaseTransfer(source, limit: Int64(limit))
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.timeoutIntervalForResource = 180
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }
            var request = URLRequest(url: source)
            request.setValue("Shiba-Peek", forHTTPHeaderField: "User-Agent")
            let (download, response) = try await session.download(for: request, delegate: rules)
            guard (response as? HTTPURLResponse)?.statusCode == 200, Self.accepts(response.url, from: source) else {
                throw UpdateFailure("无法从 GitHub 下载此版本的更新文件。")
            }
            guard let size = try download.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= limit else {
                throw UpdateFailure("下载的更新文件大小无效。")
            }
            try files.moveItem(at: download, to: dest)
        }
        return dest
    }

    private func run(_ path: String, _ arguments: [String], failure: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw UpdateFailure(failure) }
    }

    private func plist(_ app: URL) throws -> [String: Any] {
        let location = app.appendingPathComponent("Contents/Info.plist")
        _ = try localItem(location, kind: S_IFREG)
        guard let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: location), format: nil) as? [String: Any] else {
            throw UpdateFailure("无法读取桌宠版本信息。")
        }
        return info
    }

    static func validateVersions(current: [String: Any], candidate: [String: Any], tag: String, offline: Bool) throws {
        guard let wanted = PetRelease(tag: tag), let id = current["CFBundleIdentifier"] as? String, !id.isEmpty,
              offline || id == officialID, candidate["CFBundleIdentifier"] as? String == id,
              candidate["CFBundlePackageType"] as? String == "APPL", candidate["CFBundleExecutable"] as? String == "ShibaPeek",
              let oldString = current["CFBundleShortVersionString"] as? String, let old = PetRelease(tag: "v" + oldString),
              candidate["CFBundleShortVersionString"] as? String == String(wanted.tag.dropFirst()),
              let buildString = candidate["CFBundleVersion"] as? String, let build = UInt64(buildString), build > 0 else {
            throw UpdateFailure("安装包与当前桌宠或所选版本不匹配。")
        }
        if offline {
            if wanted == old, let number = current["CFBundleVersion"] as? String,
               let currentBuild = UInt64(number), build > currentBuild { return }
        } else if wanted.isNewer(than: old) { return }
        throw UpdateFailure("只能安装较新的桌宠版本。")
    }

    private func signingTeam(_ url: URL) throws -> String? {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else {
            throw UpdateFailure("无法读取桌宠签名信息。")
        }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    func install(version: String, preview: Preview? = nil, progress: @escaping @MainActor (String) -> Void) async throws {
        guard PetRelease(tag: version) != nil else { throw UpdateFailure("更新版本号无效。") }
        let target = try localURL(runningBundle)
        let parent = target.deletingLastPathComponent()
        let original = try localItem(target, kind: S_IFDIR)
        guard target.pathExtension == "app", !target.pathComponents.contains("AppTranslocation"),
              files.isWritableFile(atPath: parent.path) else {
            throw UpdateFailure("请先将桌宠移到可写入的位置，再打开桌宠并重试。")
        }
        let installed = try plist(target)
        guard preview != nil || installed["CFBundleIdentifier"] as? String == Self.officialID else {
            throw UpdateFailure("当前桌宠不支持此正式更新。")
        }
        let stage = parent.appendingPathComponent(".shiba-update-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var handedOff = false
        defer { if !handedOff { try? files.removeItem(at: stage) } }
        let expanded = stage.appendingPathComponent("expanded", isDirectory: true)
        try files.createDirectory(at: expanded, withIntermediateDirectories: false)
        await progress(preview == nil ? "正在下载更新…" : "正在读取本地预览…")
        let sums = try await fetch(Self.sumsName, tag: version, into: stage, preview: preview, limit: 128 * 1024)
        let hash = try Self.expectedHash(in: Data(contentsOf: sums))
        if let preview, hash != preview.expectedSHA256.lowercased() { throw UpdateFailure("本地预览校验值与指定版本不符。") }
        let archive = try await fetch(Self.zipName, tag: version, into: stage, preview: preview, limit: Self.zipLimit)
        await progress("正在校验安装包…")
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == hash else {
            throw UpdateFailure("安装包的 SHA-256 校验失败。")
        }
        try ReleaseArchive.validate(data)
        // bsdtar runs with its default secure path traversal rules in a new private directory.
        try run("/usr/bin/tar", ["-xkf", archive.path, "--no-same-owner", "--no-same-permissions", "-C", expanded.path], failure: "无法安全解压安装包。")
        let candidate = expanded.appendingPathComponent("Shiba Peek.app", isDirectory: true)
        try validateTree(expanded)
        let incoming = try localItem(candidate, kind: S_IFDIR)
        try Self.validateVersions(current: installed, candidate: plist(candidate), tag: version, offline: preview != nil)
        let binary = candidate.appendingPathComponent("Contents/MacOS/ShibaPeek")
        _ = try localItem(binary, kind: S_IFREG)
        guard files.isExecutableFile(atPath: binary.path) else { throw UpdateFailure("安装包缺少可执行的桌宠程序。") }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "--all-architectures", candidate.path], failure: "新版本的应用签名校验失败。")
        if let team = try signingTeam(target), try signingTeam(candidate) != team { throw UpdateFailure("新版本的签名团队与桌宠不符。") }
        // Keep the OS's first-launch protections when a downloaded archive becomes an application.
        if let quarantine = try archive.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties {
            try (candidate as NSURL).setResourceValue(quarantine, forKey: .quarantinePropertiesKey)
        } else if preview == nil {
            try (candidate as NSURL).setResourceValue([kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String], forKey: .quarantinePropertiesKey)
        }
        try Task.checkCancellation()
        let helper = target.appendingPathComponent("Contents/Helpers/ShibaReleaseInstaller")
        _ = try localItem(helper, kind: S_IFREG)
        try run("/usr/bin/codesign", ["--verify", "--strict", helper.path], failure: "更新助手的签名校验失败。")
        let copy = stage.appendingPathComponent("ShibaReleaseInstaller")
        try files.copyItem(at: helper, to: copy)
        guard try localItem(target, kind: S_IFDIR).st_ino == original.st_ino else { throw UpdateFailure("更新期间桌宠的位置已变更。") }
        let process = Process()
        process.executableURL = copy
        process.arguments = [String(getpid()), target.path, candidate.path, stage.path, String(original.st_ino), String(incoming.st_ino)]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        await progress("正在重新启动桌宠…")
        try process.run()
        handedOff = true
    }

    private func validateTree(_ directory: URL) throws {
        var enumerationError: Error?
        guard let tree = files.enumerator(at: directory, includingPropertiesForKeys: nil, errorHandler: { _, error in enumerationError = error; return false }) else {
            throw UpdateFailure("无法检查安装包内容。")
        }
        for case let file as URL in tree {
            var entry = stat()
            guard lstat(file.path, &entry) == 0, (entry.st_mode & S_IFMT == S_IFDIR || (entry.st_mode & S_IFMT == S_IFREG && entry.st_nlink == 1)),
                  entry.st_mode & 0o6000 == 0 else { throw UpdateFailure("安装包包含不支持的链接或权限。") }
        }
        if let error = enumerationError { throw error }
    }
}
