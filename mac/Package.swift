// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShibaPeek",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "ShibaPeek", resources: [.copy("Heads")], linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "ShibaPeekTests", dependencies: ["ShibaPeek"])
    ],
    swiftLanguageModes: [.v5]
)
