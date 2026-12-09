import Foundation
import Testing
@testable import ShibaPeek

@MainActor
struct CodexDesktopIPCClientTests {
    @Test func reconnectsAfterTransportFailure() async throws {
        let socketURL = try makeSocketPlaceholder()
        defer { try? FileManager.default.removeItem(at: socketURL) }

        let transport = FakeDesktopIPCTransport()
        let client = CodexDesktopIPCClient(
            socketPath: socketURL.path,
            transport: transport,
            reconnectDelay: .milliseconds(1)
        )

        client.connect()
        #expect(transport.connectPaths == [socketURL.path])

        transport.emit(.failed("socket closed"))
        #expect(client.status == .disconnected)

        try await transport.waitForConnectionAttempts(2)
        #expect(transport.connectPaths == [socketURL.path, socketURL.path])
    }

    @Test func retriesWhenSocketAppearsAfterLaunch() async throws {
        let socketURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: socketURL) }

        let transport = FakeDesktopIPCTransport()
        let client = CodexDesktopIPCClient(
            socketPath: socketURL.path,
            transport: transport,
            reconnectDelay: .milliseconds(10)
        )

        client.connect()
        #expect(client.status == .disconnected)
        #expect(transport.connectPaths.isEmpty)

        try Data().write(to: socketURL)
        try await transport.waitForConnectionAttempts(1)
        #expect(transport.connectPaths == [socketURL.path])
    }

    @Test func refollowsKnownTaskAfterReconnect() async throws {
        let socketURL = try makeSocketPlaceholder()
        defer { try? FileManager.default.removeItem(at: socketURL) }

        let transport = FakeDesktopIPCTransport()
        let client = CodexDesktopIPCClient(
            socketPath: socketURL.path,
            transport: transport,
            reconnectDelay: .milliseconds(1)
        )

        client.connect()
        transport.emit(.ready)
        try initializeClient(transport, clientID: "first-client")
        try transport.emitMessage(followingBroadcast(
            conversationID: "known-task"
        ))
        #expect(try followMessages(in: transport).count == 1)

        transport.emit(.failed("socket closed"))
        try await transport.waitForConnectionAttempts(2)
        transport.emit(.ready)
        try initializeClient(transport, clientID: "second-client")

        let follows = try followMessages(in: transport)
        #expect(follows.count == 2)
        #expect(follows.last?["sourceClientId"] as? String == "second-client")
    }

    @Test func readStateBroadcastUpdatesEveryKnownThread() throws {
        let transport = FakeDesktopIPCTransport()
        let client = CodexDesktopIPCClient(
            socketPath: "/tmp/not-used.sock",
            transport: transport
        )

        for (index, id) in ["one", "two", "three"].enumerated() {
            try transport.emitMessage(snapshotBroadcast(
                conversationID: id,
                title: "Task \(index + 1)"
            ))
            try transport.emitMessage(readStateBroadcast(
                conversationID: id,
                hasUnreadTurn: true
            ))
        }

        #expect(Set(client.activeThreads.map(\.id)) == [
            "one", "two", "three"
        ])

        try transport.emitMessage(readStateBroadcast(
            conversationID: "two",
            hasUnreadTurn: false
        ))
        #expect(Set(client.activeThreads.map(\.id)) == ["one", "three"])
    }

    private func snapshotBroadcast(
        conversationID: String,
        title: String
    ) -> [String: Any] {
        [
            "type": "broadcast",
            "version": 11,
            "method": "thread-stream-state-changed",
            "params": [
                "conversationId": conversationID,
                "hostId": "host",
                "change": [
                    "type": "snapshot",
                    "revision": 1,
                    "conversationState": [
                        "title": title,
                        "threadRuntimeStatus": ["type": "idle"],
                        "requests": [],
                        "hasUnreadTurn": false
                    ]
                ]
            ]
        ]
    }

    private func readStateBroadcast(
        conversationID: String,
        hasUnreadTurn: Bool
    ) -> [String: Any] {
        [
            "type": "broadcast",
            "version": 2,
            "method": "thread-read-state-changed",
            "params": [
                "conversationId": conversationID,
                "hostId": "host",
                "hasUnreadTurn": hasUnreadTurn
            ]
        ]
    }

    private func followingBroadcast(
        conversationID: String
    ) -> [String: Any] {
        [
            "type": "broadcast",
            "version": 1,
            "method": "thread-stream-following-changed",
            "params": [
                "conversationId": conversationID,
                "hostId": "local",
                "following": true
            ]
        ]
    }

    private func initializeClient(
        _ transport: FakeDesktopIPCTransport,
        clientID: String
    ) throws {
        let messages = try transport.sentData.map(decode)
        let initialize = try #require(messages.last(where: {
            $0["method"] as? String == "initialize"
        }))
        let requestID = try #require(initialize["requestId"] as? String)
        try transport.emitMessage([
            "type": "response",
            "requestId": requestID,
            "resultType": "success",
            "method": "initialize",
            "result": ["clientId": clientID]
        ])
    }

    private func followMessages(
        in transport: FakeDesktopIPCTransport
    ) throws -> [[String: Any]] {
        try transport.sentData.map(decode).filter {
            $0["method"] as? String == "thread-stream-following-changed"
        }
    }

    private func makeSocketPlaceholder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try Data().write(to: url)
        return url
    }

    private func decode(_ data: Data) throws -> [String: Any] {
        var decoder = DesktopIPCFrameDecoder()
        return try #require(try decoder.append(data).first)
    }

}

@MainActor
final class FakeDesktopIPCTransport: DesktopIPCTransporting {
    var onEvent: ((DesktopIPCTransportEvent) -> Void)?
    private(set) var connectPaths: [String] = []
    private(set) var sentData: [Data] = []
    private(set) var isActive = false

    func waitForConnectionAttempts(_ count: Int) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while connectPaths.count < count && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(connectPaths.count >= count)
    }

    func connect(path: String) {
        isActive = true
        connectPaths.append(path)
    }

    func send(_ data: Data) {
        sentData.append(data)
    }

    func disconnect() {
        isActive = false
    }

    func emit(_ event: DesktopIPCTransportEvent) {
        onEvent?(event)
    }

    func emitMessage(_ message: [String: Any]) throws {
        emit(.data(try DesktopIPCFrameDecoder.encode(message)))
    }
}
