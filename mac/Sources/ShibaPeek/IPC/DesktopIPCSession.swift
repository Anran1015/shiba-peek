import Foundation

enum DesktopIPCSessionState: Equatable {
    case disconnected
    case connecting
    case initializing
    case connected(clientID: String)
    case resynchronizing
}

enum DesktopIPCSessionEvent {
    case stateChanged(DesktopIPCSessionState)
    case broadcast(method: String, params: [String: Any])
}

@MainActor
final class DesktopIPCSession {
    var onEvent: ((DesktopIPCSessionEvent) -> Void)?

    private let socketPath: String
    private let transport: any DesktopIPCTransporting
    private let reconnectDelay: Duration
    private var frameDecoder = DesktopIPCFrameDecoder()
    private var initializeRequestID: String?
    private var reconnectTask: Task<Void, Never>?

    private static let initializingClientID = "initializing-client"

    init(
        socketPath: String,
        transport: any DesktopIPCTransporting,
        reconnectDelay: Duration
    ) {
        self.socketPath = socketPath
        self.transport = transport
        self.reconnectDelay = reconnectDelay
        transport.onEvent = { [weak self] event in
            self?.handle(event)
        }
    }

    func start() {
        cancelReconnect()
        attemptConnection()
    }

    func stop() {
        cancelReconnect()
        transport.onEvent = nil
        transport.disconnect()
        resetConnection()
    }

    func send(_ message: [String: Any]) {
        do {
            transport.send(try DesktopIPCFrameDecoder.encode(message))
        } catch {
            disconnectAndRetry()
        }
    }

    func resynchronize() {
        transport.disconnect()
        resetConnection()
        emit(.stateChanged(.resynchronizing))
        scheduleReconnect(after: .milliseconds(300))
    }

    private func attemptConnection() {
        guard !transport.isActive else { return }
        guard FileManager.default.fileExists(atPath: socketPath) else {
            disconnectAndRetry()
            return
        }

        initializeRequestID = nil
        frameDecoder.reset()
        emit(.stateChanged(.connecting))
        transport.connect(path: socketPath)
    }

    private func handle(_ event: DesktopIPCTransportEvent) {
        switch event {
        case .preparing:
            emit(.stateChanged(.connecting))
        case .waiting, .closed, .failed:
            disconnectAndRetry()
        case .ready:
            emit(.stateChanged(.initializing))
            sendInitialize()
        case .data(let data):
            consume(data)
        }
    }

    private func consume(_ data: Data) {
        do {
            for message in try frameDecoder.append(data) {
                handle(message)
            }
        } catch {
            disconnectAndRetry()
        }
    }

    private func handle(_ message: [String: Any]) {
        let type = message["type"] as? String

        if type == "response",
           message["requestId"] as? String == initializeRequestID {
            handleInitializeResponse(message)
            return
        }

        if type == "broadcast",
           let method = message["method"] as? String,
           let params = message["params"] as? [String: Any] {
            emit(.broadcast(method: method, params: params))
            return
        }

        if type == "client-discovery-request",
           let requestID = message["requestId"] as? String {
            send([
                "type": "client-discovery-response",
                "requestId": requestID,
                "response": ["canHandle": false]
            ])
        }
    }

    private func sendInitialize() {
        let requestID = UUID().uuidString
        initializeRequestID = requestID
        send([
            "type": "request",
            "requestId": requestID,
            "sourceClientId": Self.initializingClientID,
            "version": 0,
            "method": "initialize",
            "params": ["clientType": "codex-soft-micro"]
        ])
    }

    private func handleInitializeResponse(_ message: [String: Any]) {
        guard message["resultType"] as? String == "success",
              message["method"] as? String == "initialize",
              let result = message["result"] as? [String: Any],
              let clientID = result["clientId"] as? String
        else {
            disconnectAndRetry()
            return
        }

        initializeRequestID = nil
        emit(.stateChanged(.connected(clientID: clientID)))
    }

    private func disconnectAndRetry() {
        transport.disconnect()
        resetConnection()
        emit(.stateChanged(.disconnected))
        scheduleReconnect()
    }

    private func resetConnection() {
        initializeRequestID = nil
        frameDecoder.reset()
    }

    private func scheduleReconnect(after delay: Duration? = nil) {
        guard reconnectTask == nil else { return }

        reconnectTask = Task { @MainActor [weak self] in
            guard let wait = delay ?? self?.reconnectDelay else { return }
            do {
                try await Task.sleep(for: wait)
            } catch {
                return
            }

            guard let self, !Task.isCancelled else { return }
            reconnectTask = nil
            attemptConnection()
        }
    }

    private func cancelReconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
    }

    private func emit(_ event: DesktopIPCSessionEvent) {
        onEvent?(event)
    }
}
