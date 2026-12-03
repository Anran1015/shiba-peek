import Foundation
import Testing
@testable import ShibaPeek

@MainActor
struct DesktopIPCSessionTests {
    @Test func initializesThenPublishesConnectedSession() throws {
        let socketURL = try makeSocketPlaceholder()
        defer { try? FileManager.default.removeItem(at: socketURL) }

        let transport = SessionTestTransport()
        let session = DesktopIPCSession(
            socketPath: socketURL.path,
            transport: transport,
            reconnectDelay: .seconds(1)
        )
        var states: [DesktopIPCSessionState] = []
        session.onEvent = { event in
            guard case .stateChanged(let state) = event else { return }
            states.append(state)
        }

        session.start()
        transport.emit(.ready)

        let initialize = try #require(try transport.messages.last)
        let requestID = try #require(initialize["requestId"] as? String)
        #expect(initialize["method"] as? String == "initialize")

        try transport.emitMessage([
            "type": "response",
            "requestId": requestID,
            "resultType": "success",
            "method": "initialize",
            "result": ["clientId": "client-1"]
        ])

        #expect(states == [
            .connecting,
            .initializing,
            .connected(clientID: "client-1")
        ])
    }

    @Test func declinesDesktopClientDiscoveryRequests() throws {
        let socketURL = try makeSocketPlaceholder()
        defer { try? FileManager.default.removeItem(at: socketURL) }

        let transport = SessionTestTransport()
        let session = DesktopIPCSession(
            socketPath: socketURL.path,
            transport: transport,
            reconnectDelay: .seconds(1)
        )
        session.start()

        try transport.emitMessage([
            "type": "client-discovery-request",
            "requestId": "discovery-1"
        ])

        let response = try #require(try transport.messages.last)
        #expect(response["type"] as? String == "client-discovery-response")
        #expect(response["requestId"] as? String == "discovery-1")
        let result = try #require(response["response"] as? [String: Any])
        #expect(result["canHandle"] as? Bool == false)
    }

    private func makeSocketPlaceholder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try Data().write(to: url)
        return url
    }
}

@MainActor
private final class SessionTestTransport: DesktopIPCTransporting {
    var onEvent: ((DesktopIPCTransportEvent) -> Void)?
    private(set) var isActive = false
    private(set) var sentData: [Data] = []

    var messages: [[String: Any]] {
        get throws {
            try sentData.compactMap { data in
                var decoder = DesktopIPCFrameDecoder()
                return try decoder.append(data).first
            }
        }
    }

    func connect(path: String) {
        isActive = true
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
