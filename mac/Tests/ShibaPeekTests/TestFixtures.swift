import AppKit
import Testing
@testable import ShibaPeek

enum TestFixtures {
    static func activity(
        id: String,
        status: CodexActivityStatus,
        startedAt: TimeInterval?
    ) -> CodexThreadActivity {
        CodexThreadActivity(
            id: id,
            title: id,
            cwd: nil,
            status: status,
            work: nil,
            turnStartedAt: startedAt.map(Date.init(timeIntervalSince1970:)),
            turnCompletedAt: nil,
            updatedAt: nil
        )
    }

    static func runningState(
        items: [[String: Any]]
    ) -> [String: Any] {
        [
            "title": "Running",
            "threadRuntimeStatus": ["type": "active"],
            "requests": [],
            "turnHistory": [
                "history": [
                    "entitiesByKey": [
                        "active-turn": [
                            "status": "inProgress",
                            "turnStartedAtMs": 1000,
                            "items": items
                        ]
                    ]
                ]
            ]
        ]
    }
}

@MainActor
extension NSMenu {
    func modeControl() throws -> PetModeControl {
        try #require(items.compactMap { $0.view as? PetModeControl }.first)
    }
}

@MainActor
extension PetCoatControl {
    func swatch(for coat: PetCoat) throws -> NSButton {
        let buttons = try #require(accessibilityChildren() as? [NSButton])
        return try #require(buttons.first { $0.accessibilityLabel() == coat.title })
    }
}
