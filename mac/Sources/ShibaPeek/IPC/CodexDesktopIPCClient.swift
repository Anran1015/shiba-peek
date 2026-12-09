import Combine
import Foundation
import AppKit

enum CodexConnectionStatus {
    case notConnected, disconnected, connecting, initializing, connected, resynchronizing, waiting, unavailable

    var title: String {
        switch self {
        case .notConnected: return L10n.text("未连接", "Not connected")
        case .disconnected: return L10n.text("已断开", "Disconnected")
        case .connecting: return L10n.text("正在连接 Desktop IPC…", "Connecting to Codex…")
        case .initializing: return L10n.text("已连接，正在初始化…", "Connected, getting ready…")
        case .connected: return L10n.text("已连接", "Connected")
        case .resynchronizing: return L10n.text("正在重新同步…", "Syncing again…")
        case .waiting: return L10n.text("等待 Codex", "Waiting for Codex")
        case .unavailable: return L10n.text("状态同步不可用", "Status sync unavailable")
        }
    }
}

@MainActor
final class CodexDesktopIPCClient: ObservableObject {
    @Published private(set) var status: CodexConnectionStatus = .notConnected
    @Published private(set) var isConnected = false
    @Published private(set) var activeThreads: [CodexThreadActivity] = []
    @Published private(set) var attentionAvailable = false
    private var ipcConnected = false
    private var nativeSnapshot: NativeSnapshot?
    private var nativeTimer: Timer?
    private let remote = RemoteApprovalMonitor()
    func selectDevBox(_ alias: String?) { remote.selectHost(alias) }
    var remoteApprovalHosts: Int { remote.readyHosts }
    private var polling = false
    private var stopped = false
    private var nativeRead: Task<Void, Never>?
    private let nativeReader = NativeActivityReader()

    private let session: DesktopIPCSession
    private let projection: CodexActivityProjection
    private let completedSince: Date?
    private var subscriptions = DesktopIPCSubscriptionRegistry()

    init(
        socketPath: String? = nil,
        transport: (any DesktopIPCTransporting)? = nil,
        reconnectDelay: Duration = .seconds(1),
        initialTargets: [DesktopIPCFollowTarget] = [],
        nativeFallback: Bool = false,
        completedSince: Date? = nil
    ) {
        self.completedSince = completedSince
        projection = CodexActivityProjection(completedSince:completedSince)
        let resolvedTransport: any DesktopIPCTransporting =
            transport ?? DesktopIPCTransport()
        session = DesktopIPCSession(
            socketPath: socketPath ?? DesktopIPCEndpoint.socketPath(),
            transport: resolvedTransport,
            reconnectDelay: reconnectDelay
        )
        session.onEvent = { [weak self] event in
            self?.handle(event)
        }
        for target in initialTargets {
            _ = subscriptions.observeFollowingChange([
                "following": true, "conversationId": target.conversationID,
                "hostId": target.hostID
            ])
        }
        if nativeFallback {
            remote.onChange = { [weak self] in
                guard let self, !self.stopped else { return }
                if self.ipcConnected { self.publishActivities() } else { self.publishNative() }
            }
            nativeTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.pollNative() }
            }
            pollNative()
        }
    }

    func connect() {
        guard !stopped else { return }
        session.start()
    }

    func stop() {
        stopped = true
        remote.stop()
        nativeRead?.cancel()
        nativeRead = nil
        nativeTimer?.invalidate()
        nativeTimer = nil
        session.stop()
    }

    private func handle(_ event: DesktopIPCSessionEvent) {
        switch event {
        case .stateChanged(let state):
            handleSessionState(state)
        case .broadcast(let method, let params):
            handleBroadcast(method: method, params: params)
        }
    }

    private var hasFallback: Bool { nativeSnapshot != nil || remote.readyHosts > 0 }

    private func handleSessionState(_ state: DesktopIPCSessionState) {
        switch state {
        case .disconnected:
            ipcConnected = false
            subscriptions.disconnect()
            projection.retainUnreadActivities()
            if hasFallback { publishNative(); return }
            activeThreads = []
            isConnected = false
            attentionAvailable = false
            status = .disconnected

        case .connecting:
            if hasFallback { publishNative(); return }
            isConnected = false
            status = .connecting

        case .initializing:
            if hasFallback { publishNative(); return }
            isConnected = false
            status = .initializing

        case .connected(let clientID):
            ipcConnected = true
            attentionAvailable = true
            isConnected = true
            status = .connected
            subscriptions.connect(clientID: clientID).forEach(session.send)
            publishActivities()

        case .resynchronizing:
            ipcConnected = false
            subscriptions.disconnect()
            projection.retainUnreadActivities()
            if hasFallback { publishNative(); return }
            isConnected = false
            status = .resynchronizing
            publishNative()
        }
    }

    private func handleBroadcast(
        method: String,
        params: [String: Any]
    ) {
        if method == DesktopIPCSubscriptionRegistry.followingChangedMethod {
            if let message = subscriptions.observeFollowingChange(params) {
                session.send(message)
            }
            return
        }

        switch projection.apply(method: method, params: params) {
        case .updated:
            publishActivities()
        case .requiresResync:
            session.resynchronize()
        case .archived(let conversationID):
            subscriptions.archive(conversationID: conversationID)
            publishActivities()
        case .ignored:
            break
        }
    }

    private func publishActivities() {
        if completedSince != nil, let nativeSnapshot {
            activeThreads = remote.merging(projection.activities(includingNativeCompletions:nativeSnapshot.threads))
        } else { activeThreads = remote.merging(projection.activities) }
    }

    private func pollNative() {
        guard !stopped else { return }
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").isEmpty
        guard running else {
            nativeSnapshot = nil
            remote.stop()
            if ipcConnected { return }
            isConnected = false; activeThreads = []; status = .waiting; return
        }
        remote.refresh()
        guard !polling, !ipcConnected || completedSince != nil else { return }
        polling = true
        nativeRead = Task { [weak self, nativeReader, completedSince] in
            guard !Task.isCancelled else { return }
            let snapshot = await nativeReader.snapshot(completedSince:completedSince)
            guard let self else { return }
            self.polling = false
            guard !self.stopped else { return }
            self.nativeSnapshot = snapshot
            if self.ipcConnected { self.publishActivities(); return }
            if snapshot == nil && self.remote.readyHosts == 0 {
                self.isConnected = false
                self.activeThreads = []
                self.attentionAvailable = false
                self.status = .unavailable
            } else {
                self.publishNative()
            }
        }
    }
    private func publishNative() {
        guard hasFallback else {
            activeThreads = []; isConnected = false; attentionAvailable = false
            return
        }
        activeThreads = remote.merging(nativeSnapshot?.threads ?? [])
        isConnected = true
        attentionAvailable = nativeSnapshot?.hooksObserved ?? (remote.readyHosts > 0)
        status = .connected
    }
}
