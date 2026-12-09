import AppKit
import Darwin

/// Discover only the SSH transport owned by a running Codex desktop helper. Never
/// enumerate ~/.ssh/config or initiate connections to previously used machines.
enum ConnectedCodexSSH {
    static func hosts() -> Set<String> {
        var result = Set<String>()
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex") {
            guard let bundle = app.bundleURL else { continue }
            let root = app.processIdentifier
            let helpers = children(of: root).filter { path(of: $0).hasPrefix(bundle.path + "/Contents/") }
            for parent in [root] + helpers {
                for child in children(of: parent) where path(of: child) == "/usr/bin/ssh" {
                    if let alias = alias(arguments: arguments(of: child)) { result.insert(alias) }
                }
            }
        }
        return result
    }

    static func validAlias(_ host: String) -> Bool {
        !host.isEmpty && host.utf8.count <= 253 && host.range(of: #"\A[a-zA-Z0-9][a-zA-Z0-9._-]{0,252}\z"#, options: .regularExpression) != nil
    }

    static func alias(arguments: [String]) -> String? {
        guard arguments.first == "/usr/bin/ssh", arguments.contains("-T"),
              let command = arguments.last, command.contains("exec codex app-server proxy") else { return nil }
        let host: String
        if command.hasPrefix("sh -c "), arguments.count >= 3 {
            host = arguments[arguments.count - 2]
        } else if let shell = arguments.firstIndex(of: "sh"), shell > 1,
                  arguments.dropFirst(shell + 1).first == "-c" {
            host = arguments[shell - 1]
        } else { return nil }
        guard validAlias(host) else { return nil }
        return host
    }

    private static func children(of parent: pid_t) -> [pid_t] {
        var children = [pid_t](repeating: 0, count: 512)
        let count = children.withUnsafeMutableBytes { proc_listchildpids(parent, $0.baseAddress, Int32($0.count)) }
        return count > 0 ? children.filter { $0 > 0 } : []
    }

    private static func path(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let count = buffer.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
        return count > 0 ? String(cString: buffer) : ""
    }

    private static func arguments(of pid: pid_t) -> [String] {
        var query = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size > 4, size <= 2_097_152 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return [] }
        let argc = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard (1...256).contains(argc), var start = bytes[4..<size].firstIndex(of: 0) else { return [] }
        while start < size && bytes[start] == 0 { start += 1 }
        var result: [String] = []
        for _ in 0..<argc {
            guard start < size, let end = bytes[start..<size].firstIndex(of: 0) else { return [] }
            result.append(String(decoding: bytes[start..<end], as: UTF8.self))
            start = end + 1
        }
        return result
    }
}
