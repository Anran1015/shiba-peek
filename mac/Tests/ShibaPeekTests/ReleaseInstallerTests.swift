import CryptoKit
import Foundation
import Testing
@testable import ShibaPeek

struct ReleaseInstallerTests {
    private let files = FileManager.default
    private let id = "local.anran.shibapeek"
    private func info(_ version: String = "0.7.12", _ build: String = "36", id: String = "local.anran.shibapeek") -> [String: String] {
        ["CFBundleIdentifier": id, "CFBundleVersion": build, "CFBundleShortVersionString": version,
         "CFBundleExecutable": "ShibaPeek", "CFBundlePackageType": "APPL"]
    }

    @Test func publicUpdateAndOfflineRehearsalUseDistinctVersionRules() throws {
        let current = info(), tag = "v0.7.12"
        try ReleaseInstaller.validateVersions(current: current, candidate: info("0.8.0", "1"), tag: "v0.8.0", offline: false)
        try ReleaseInstaller.validateVersions(current: current, candidate: info("0.7.12", "37"), tag: tag, offline: true)
        for (next, expected, offline) in [(info("0.7.11", "99"), "v0.7.11", false), (info("0.7.12", "37"), tag, false),
                                          (info("0.8.0", "39"), "v0.8.0", true), (info(), tag, true), (info("0.7.12", "35"), tag, true),
                                          (info("0.7.12", "37", id: "org.other"), tag, true), (info("0.7.12", "37"), "v0.7.13", true)] {
            #expect(throws: (any Error).self) { try ReleaseInstaller.validateVersions(current: current, candidate: next, tag: expected, offline: offline) }
        }
        let fixture = info(id: "org.fixture"), candidate = info("0.7.12", "37", id: "org.fixture")
        try ReleaseInstaller.validateVersions(current: fixture, candidate: candidate, tag: tag, offline: true)
        #expect(throws: (any Error).self) {
            try ReleaseInstaller.validateVersions(current: fixture, candidate: info("0.7.13", "39", id: "org.fixture"), tag: "v0.7.13", offline: false)
        }
    }

    @Test func checksumMustMatchOneExactOfficialAssetName() throws {
        let sha = String(repeating: "bc", count: 32), mac = ReleaseInstaller.zipName
        let correct = "\(sha)  Shiba-Peek-Windows.zip\n\(sha)  \(mac)\n"
        #expect(try ReleaseInstaller.expectedHash(in: Data(correct.utf8)) == sha)
        #expect(try ReleaseInstaller.expectedHash(in: Data("\(sha) *\(mac)\r\n".utf8)) == sha)
        for item in [correct + correct, "12  \(mac)", "\(sha)  \(mac).bak", "\(sha)  ./\(mac)", "\(sha.dropLast())z  \(mac)"] {
            #expect(throws: (any Error).self) { try ReleaseInstaller.expectedHash(in: Data(item.utf8)) }
        }
    }

    @Test func downloadsStayOnOfficialReleaseOrAllowedCDNs() {
        let source = URL(string: "https://github.com/Anran1015/shiba-peek/releases/download/v0.7.13/Shiba-Peek-Mac.zip")!
        #expect(ReleaseInstaller.accepts(source, from: source))
        #expect(ReleaseInstaller.accepts(URL(string: "https://release-assets.githubusercontent.com/download?sig=example"), from: source))
        for url in ["https://example.org/a", "https://github.com/another/project", "https://release-assets.githubusercontent.com.example.org/download",
                    "http://objects.githubusercontent.com/download", "https://other@release-assets.githubusercontent.com/a", "https://objects.githubusercontent.com:8443/a"] {
            #expect(!ReleaseInstaller.accepts(URL(string: url), from: source))
        }
    }

    private func temporaryRoot() throws -> URL {
        let root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return root
    }
    private func app(in directory: URL, build: String) throws -> URL {
        let bundle = directory.appendingPathComponent("Shiba Peek.app")
        let mac = bundle.appendingPathComponent("Contents/MacOS")
        try files.createDirectory(at: mac, withIntermediateDirectories: true)
        let binary = mac.appendingPathComponent("ShibaPeek")
        try Data("fixture".utf8).write(to: binary)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        let plist = try PropertyListSerialization.data(fromPropertyList: info("0.7.12", build), format: .xml, options: 0)
        try plist.write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        return bundle
    }
    private func pack(_ app: URL, at dest: URL) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent", app.path, dest.path]
        try process.run(); process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        return try Data(contentsOf: dest)
    }

    @Test func preflightChecksPathsLocalNamesSymlinksAndTruncation() throws {
        let root = try temporaryRoot()
        defer { try? files.removeItem(at: root) }
        let bundle = try app(in: root, build: "37"), dest = root.appendingPathComponent("valid.zip")
        let data = try pack(bundle, at: dest)
        try ReleaseArchive.validate(data)
        #expect(throws: (any Error).self) { try ReleaseArchive.validate(Data(data.dropLast())) }
        let good = Data("Shiba Peek.app/Contents/MacOS/ShibaPeek".utf8)
        let bad = Data("Shiba Peek.app/Contents/../xx/ShibaPeek".utf8)
        try #require(good.count == bad.count)
        var ambiguous = data
        let first = try #require(ambiguous.range(of: good))
        ambiguous.replaceSubrange(first, with: bad)
        #expect(throws: (any Error).self) { try ReleaseArchive.validate(ambiguous) }
        while let found = ambiguous.range(of: good) { ambiguous.replaceSubrange(found, with: bad) }
        #expect(throws: (any Error).self) { try ReleaseArchive.validate(ambiguous) }
        try files.createSymbolicLink(at: bundle.appendingPathComponent("Contents/link"), withDestinationURL: root)
        let linkArchive = try pack(bundle, at: root.appendingPathComponent("link.zip"))
        #expect(throws: (any Error).self) { try ReleaseArchive.validate(linkArchive) }
    }

    @Test func badHashAndUnsignedBundleLeaveRunningFixtureInPlace() async throws {
        let root = try temporaryRoot()
        defer { try? files.removeItem(at: root) }
        let installed = try app(in: root, build: "36"), directory = root.appendingPathComponent("release")
        let candidate = try app(in: directory, build: "37")
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let data = try pack(candidate, at: directory.appendingPathComponent(ReleaseInstaller.zipName))
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let sums = directory.appendingPathComponent(ReleaseInstaller.sumsName)
        let installedPlist = installed.appendingPathComponent("Contents/Info.plist")
        let before = try Data(contentsOf: installedPlist)
        for (manifest, pinned, expectedError) in [(hash, String(repeating: "0", count: 64), L10n.text("本地预览校验值", "local preview checksum")),
                                                (String(repeating: "0", count: 64), String(repeating: "0", count: 64), "SHA-256"),
                                                (hash, hash, L10n.text("签名校验失败", "signature verification"))] {
            try Data("\(manifest)  \(ReleaseInstaller.zipName)\n".utf8).write(to: sums)
            do {
                try await ReleaseInstaller(runningBundle: installed).install(version: "v0.7.12", preview: .init(directory: directory, expectedSHA256: pinned)) { _ in }
                Issue.record("Invalid fixture must stop before handoff")
            } catch { #expect(error.localizedDescription.contains(expectedError), "\(error)") }
            #expect(try Data(contentsOf: installedPlist) == before)
            let filesAtRoot = try files.contentsOfDirectory(atPath: root.path)
            #expect(!filesAtRoot.contains(where: { $0.hasPrefix(".shiba-update-") }))
        }
    }
}
