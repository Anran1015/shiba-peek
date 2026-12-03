import Foundation

struct DesktopIPCFollowTarget: Hashable {
    let conversationID: String
    let hostID: String
}

struct DesktopIPCSubscriptionRegistry {
    static let followingChangedMethod = "thread-stream-following-changed"
    static let followingChangedVersion = 1

    private var clientID: String?
    private var knownTargets: Set<DesktopIPCFollowTarget> = []
    private var followedTargets: Set<DesktopIPCFollowTarget> = []

    mutating func connect(clientID: String) -> [[String: Any]] {
        self.clientID = clientID
        followedTargets.removeAll(keepingCapacity: true)
        var messages: [[String: Any]] = []
        for target in knownTargets {
            if let message = followMessageIfNeeded(target) {
                messages.append(message)
            }
        }
        return messages
    }

    mutating func disconnect() {
        clientID = nil
        followedTargets.removeAll(keepingCapacity: true)
    }

    mutating func observeFollowingChange(
        _ params: [String: Any]
    ) -> [String: Any]? {
        guard params["following"] as? Bool == true,
              let conversationID = params["conversationId"] as? String,
              let hostID = params["hostId"] as? String
        else {
            return nil
        }

        let target = DesktopIPCFollowTarget(
            conversationID: conversationID,
            hostID: hostID
        )
        knownTargets.insert(target)
        return followMessageIfNeeded(target)
    }

    mutating func archive(conversationID: String) {
        knownTargets = Set(knownTargets.filter {
            $0.conversationID != conversationID
        })
        followedTargets = Set(followedTargets.filter {
            $0.conversationID != conversationID
        })
    }

    private mutating func followMessageIfNeeded(
        _ target: DesktopIPCFollowTarget
    ) -> [String: Any]? {
        guard let clientID,
              followedTargets.insert(target).inserted
        else {
            return nil
        }

        return [
            "type": "broadcast",
            "sourceClientId": clientID,
            "version": Self.followingChangedVersion,
            "method": Self.followingChangedMethod,
            "params": [
                "conversationId": target.conversationID,
                "hostId": target.hostID,
                "following": true
            ]
        ]
    }
}
