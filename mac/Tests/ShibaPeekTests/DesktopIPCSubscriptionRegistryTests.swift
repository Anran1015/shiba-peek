import Testing
@testable import ShibaPeek

struct DesktopIPCSubscriptionRegistryTests {
    @Test func followsTargetDiscoveredBeforeConnection() throws {
        var registry = DesktopIPCSubscriptionRegistry()

        #expect(registry.observeFollowingChange(followingParams()) == nil)
        let messages = registry.connect(clientID: "client-1")

        let message = try #require(messages.first)
        #expect(messages.count == 1)
        #expect(message["method"] as? String
            == "thread-stream-following-changed")
        #expect(message["version"] as? Int == 1)
        #expect(message["sourceClientId"] as? String == "client-1")
        let params = try #require(message["params"] as? [String: Any])
        #expect(params["conversationId"] as? String == "thread-1")
        #expect(params["hostId"] as? String == "local")
        #expect(params["following"] as? Bool == true)
    }

    @Test func ignoresDuplicateAndStoppedFollowingChanges() {
        var registry = DesktopIPCSubscriptionRegistry()
        _ = registry.connect(clientID: "client")

        #expect(registry.observeFollowingChange(followingParams()) != nil)
        #expect(registry.observeFollowingChange(followingParams()) == nil)
        #expect(registry.observeFollowingChange(followingParams(
            following: false
        )) == nil)
    }

    @Test func reconnectRefollowsKnownTarget() throws {
        var registry = DesktopIPCSubscriptionRegistry()
        _ = registry.connect(clientID: "first")
        _ = registry.observeFollowingChange(followingParams())

        registry.disconnect()
        let messages = registry.connect(clientID: "second")

        let message = try #require(messages.first)
        #expect(message["sourceClientId"] as? String == "second")
    }

    @Test func archivedTargetIsNotRefollowed() {
        var registry = DesktopIPCSubscriptionRegistry()
        _ = registry.connect(clientID: "first")
        _ = registry.observeFollowingChange(followingParams())

        registry.archive(conversationID: "thread-1")
        registry.disconnect()

        #expect(registry.connect(clientID: "second").isEmpty)
    }

    private func followingParams(
        following: Bool = true
    ) -> [String: Any] {
        [
            "conversationId": "thread-1",
            "hostId": "local",
            "following": following
        ]
    }
}
