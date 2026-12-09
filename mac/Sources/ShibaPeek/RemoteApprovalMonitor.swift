import Foundation

/// Each line is a complete snapshot from one host. Request IDs are host-local;
/// combining events by numeric request ID can dismiss another host's approval.
@MainActor
final class RemoteApprovalMonitor {
    struct Pending: Decodable { let id: String; let name: String }
    @MainActor private final class Connection {
        let process: Process
        var seenAt = ProcessInfo.processInfo.systemUptime
        var rows: [CodexThreadActivity]?
        init(_ process: Process) { self.process = process }
    }
    typealias Launch = (String) throws -> (Process, Pipe)
    var onChange: (() -> Void)?
    private var selectedHost: String?
    private let discover: () -> Set<String>
    private let launch: Launch
    private var connections: [String:Connection] = [:]
    private var retryAfter: [String:TimeInterval] = [:]
    private var lastDiscovery = -Double.infinity
    var readyHosts: Int { connections.values.filter { $0.rows != nil }.count }

    init(discover: @escaping () -> Set<String> = ConnectedCodexSSH.hosts,
         launch: @escaping Launch = RemoteApprovalMonitor.startObserver) {
        self.discover = discover
        self.launch = launch
    }

    func selectHost(_ requested: String?) {
        let host = requested.flatMap { ConnectedCodexSSH.validAlias($0) ? $0 : nil }
        guard host != selectedHost else { return }
        selectedHost = host
        stop()
    }

    func refresh(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let selectedHost else { return }
        guard now - lastDiscovery >= 3 else { return }
        lastDiscovery = now
        let active = discover().intersection([selectedHost])
        for (host, connection) in connections where !active.contains(host) || now - connection.seenAt > 20 {
            disconnect(host)
            retryAfter[host] = now + 5
        }
        retryAfter = retryAfter.filter { active.contains($0.key) }
        for host in active where connections[host] == nil && now >= (retryAfter[host] ?? 0) {
            do {
                let (process, pipe) = try launch(host)
                let connection = Connection(process)
                connections[host] = connection
                let output = pipe.fileHandleForReading
                DispatchQueue.global(qos: .utility).async { [weak self, weak connection] in
                    var buffer = Data()
                    stream: while true {
                        let data = output.availableData
                        guard !data.isEmpty else { break }
                        buffer.append(data)
                        while let end = buffer.firstIndex(of: 10) {
                            guard end - buffer.startIndex <= 1_048_576,
                                  let rows = try? JSONDecoder().decode([Pending].self, from: buffer[..<end]),
                                  rows.allSatisfy({ UUID(uuidString: $0.id) != nil }) else { break stream }
                            buffer.removeSubrange(...end)
                            DispatchQueue.main.async { [weak self, weak connection] in
                                guard let self, let connection, connections[host] === connection else { return }
                                let previous = connection.rows
                                connection.rows = Self.rows(rows, host: host)
                                connection.seenAt = ProcessInfo.processInfo.systemUptime
                                if connection.rows != previous { onChange?() }
                            }
                        }
                        if buffer.count > 1_048_576 { break }
                    }
                    try? output.close()
                    DispatchQueue.main.async { [weak self, weak connection] in
                        guard let self, let connection, connections[host] === connection else { return }
                        retryAfter[host] = ProcessInfo.processInfo.systemUptime + 15
                        disconnect(host)
                    }
                }
            } catch { retryAfter[host] = now + 15 }
        }
    }

    private func disconnect(_ host: String) {
        guard let old = connections.removeValue(forKey:host) else { return }
        if old.process.isRunning { old.process.terminate() }
        if old.rows != nil { onChange?() }
    }

    func stop() {
        for host in Array(connections.keys) { disconnect(host) }
        retryAfter.removeAll()
        lastDiscovery = -.infinity
    }

    func merging(_ local: [CodexThreadActivity]) -> [CodexThreadActivity] {
        let remote = connections.keys.sorted().flatMap { connections[$0]?.rows ?? [] }
        guard !remote.isEmpty else { return local }
        let pending = Set(remote.map(\.id))
        return remote + local.filter { !pending.contains($0.id) || $0.completionTurnID != nil }
    }

    private static func rows(_ pending: [Pending], host: String) -> [CodexThreadActivity] {
        var used = Set<String>()
        return pending.filter { used.insert($0.id).inserted }.map { item in
            let title = CodexThreadActivity.sourceTitle(name: item.name, title: nil)
            return .init(id: item.id, title: title.isEmpty ? host : title, cwd: nil,
                         status: .awaitingApproval, work: nil, turnStartedAt: nil,
                         turnCompletedAt: nil, updatedAt: nil, hostID: "remote-ssh-discovered:" + host)
        }
    }

    nonisolated static func startObserver(_ host: String) throws -> (Process, Pipe) {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        guard let script = bundle.url(forResource:"remote_approvals", withExtension:"py") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/ssh")
        process.arguments = ["-T", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes", "-o", "UpdateHostKeys=no",
                             "-o", "ClearAllForwardings=yes", "-o", "ForwardAgent=no", "-o", "ForwardX11=no",
                             "-o", "PermitLocalCommand=no", "-o", "ControlMaster=no", "-o", "ControlPath=none",
                             "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2",
                             "--", host, "exec python3 -IBu -"]
        let input = try FileHandle(forReadingFrom: script)
        defer { try? input.close() }
        process.standardInput = input
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        return (process, pipe)
    }
}
