// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShibaPeek",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CWander"),
        .executableTarget(name: "ShibaPeek", dependencies: ["CWander"], resources: [.copy("Heads"), .copy("Games"), .copy("ProductVersion.txt"), .copy("remote_approvals.py")], linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "ShibaPeekTests", dependencies: ["ShibaPeek"])
    ],
    swiftLanguageModes: [.v5]
)
