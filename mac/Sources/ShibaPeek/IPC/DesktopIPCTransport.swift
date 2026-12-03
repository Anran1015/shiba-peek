import Foundation
import Network

enum DesktopIPCTransportEvent {
    case preparing
    case waiting(String)
    case ready
    case data(Data)
    case closed
    case failed(String)
}

@MainActor
protocol DesktopIPCTransporting: AnyObject {
    var onEvent: ((DesktopIPCTransportEvent) -> Void)? { get set }
    var isActive: Bool { get }

    func connect(path: String)
    func send(_ data: Data)
    func disconnect()
}

@MainActor
final class DesktopIPCTransport: DesktopIPCTransporting {
    var onEvent: ((DesktopIPCTransportEvent) -> Void)?

    private let queue = DispatchQueue(label: "CodexSoftMicro.desktop-ipc")
    private var connection: NWConnection?

    var isActive: Bool {
        connection != nil
    }

    func connect(path: String) {
        guard connection == nil else { return }

        let connection = NWConnection(
            to: .unix(path: path),
            using: .tcp
        )
        self.connection = connection

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            Task { @MainActor in
                guard self.connection === connection else { return }
                self.handle(state)
            }
        }

        connection.start(queue: queue)
        receiveNext(on: connection)
    }

    func send(_ data: Data) {
        guard let connection else { return }

        connection.send(
            content: data,
            completion: .contentProcessed { [weak self, weak connection] error in
                guard let error, let self, let connection else { return }
                Task { @MainActor in
                    guard self.connection === connection else { return }
                    self.onEvent?(.failed(error.localizedDescription))
                }
            }
        )
    }

    func disconnect() {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
    }

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .setup, .preparing:
            onEvent?(.preparing)
        case .waiting(let error):
            onEvent?(.waiting(error.localizedDescription))
        case .ready:
            onEvent?(.ready)
        case .failed(let error):
            connection = nil
            onEvent?(.failed(error.localizedDescription))
        case .cancelled:
            connection = nil
            onEvent?(.closed)
        @unknown default:
            onEvent?(.failed("未知连接状态"))
        }
    }

    private func receiveNext(on connection: NWConnection) {
        connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: 64 * 1024
        ) { [weak self, weak connection] data, _, isComplete, error in
            guard let self, let connection else { return }

            Task { @MainActor in
                guard self.connection === connection else { return }

                if let data, !data.isEmpty {
                    self.onEvent?(.data(data))
                }
                if let error {
                    self.disconnect()
                    self.onEvent?(.failed(error.localizedDescription))
                    return
                }
                if isComplete {
                    self.disconnect()
                    self.onEvent?(.closed)
                    return
                }
                self.receiveNext(on: connection)
            }
        }
    }
}
