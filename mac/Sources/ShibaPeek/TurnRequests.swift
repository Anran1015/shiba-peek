import Foundation

/// Follow only the active turn's local tool lifecycle. Arguments, prompts and outputs
/// are never decoded into the status model. Unrelated commands cannot create a badge.
struct TurnRequests {
    enum Kind { case question, permission }
    var pending: [String:Kind] = [:]
    var finished: Set<String> = []
}

final class TurnRequestReader {
    private struct Cursor {
        var turn: String
        var url: URL
        var inode: UInt64
        var start: UInt64
        var position: UInt64
        var fragment = Data()
        var skipping = false
        var signals = TurnRequests()
    }
    private struct Record: Decodable {
        struct Meta: Decodable { let type: String?; let name: String?; let call_id: String? }
        let type: String
        let payload: Meta
    }
    private var cursors: [String:Cursor] = [:]

    func retain(active: Set<String>) { cursors = cursors.filter { active.contains($0.key) } }

    func read(thread: String, turn: String, path: String, start: UInt64, home: URL) -> TurnRequests {
        let url = URL(fileURLWithPath:path).resolvingSymlinksInPath().standardizedFileURL
        let directory = home.appendingPathComponent("sessions").resolvingSymlinksInPath().standardizedFileURL
        guard url.path.hasPrefix(directory.path + "/"), url.pathExtension == "jsonl",
              let info = try? FileManager.default.attributesOfItem(atPath:url.path), info[.type] as? FileAttributeType == .typeRegular,
              let size = (info[.size] as? NSNumber)?.uint64Value, let inode = (info[.systemFileNumber] as? NSNumber)?.uint64Value,
              start <= size else { return TurnRequests() }
        var cursor = cursors.removeValue(forKey:thread) ?? Cursor(turn:turn,url:url,inode:inode,start:start,position:start)
        if cursor.url != url || cursor.turn != turn || cursor.inode != inode || cursor.start != start || cursor.position > size {
            cursor = Cursor(turn:turn,url:url,inode:inode,start:start,position:start)
        }
        defer { cursors[thread] = cursor }
        guard cursor.position < size, let handle = try? FileHandle(forReadingFrom:url) else { return cursor.signals }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset:cursor.position)
            let end = min(size, cursor.position + 16*1024*1024)
            while cursor.position < end {
                guard let chunk = try handle.read(upToCount:Int(min(128*1024,end-cursor.position))), !chunk.isEmpty else { break }
                cursor.position += UInt64(chunk.count)
                var left = chunk.startIndex
                while left < chunk.endIndex {
                    let newline = chunk[left...].firstIndex(of:10)
                    let right = newline ?? chunk.endIndex
                    if !cursor.skipping {
                        if cursor.fragment.count + (right-left) <= 2*1024*1024 {
                            cursor.fragment.append(contentsOf:chunk[left..<right])
                        } else { cursor.fragment.removeAll(); cursor.skipping = true }
                    }
                    guard let newline else { break }
                    if !cursor.skipping { Self.apply(cursor.fragment,to:&cursor.signals) }
                    cursor.fragment.removeAll(keepingCapacity:false); cursor.skipping = false
                    left = newline+1
                }
            }
        } catch { return cursor.signals }
        return cursor.position == size ? cursor.signals : TurnRequests()
    }

    private static let calls = Data("function_call".utf8)
    private static let custom = Data("custom_tool_call".utf8)
    private static func apply(_ line: Data, to signals: inout TurnRequests) {
        guard line.range(of:calls) != nil || line.range(of:custom) != nil,
              let event = try? JSONDecoder().decode(Record.self,from:line), event.type == "response_item",
              let id = event.payload.call_id, !id.isEmpty else { return }
        switch event.payload.type {
        case "function_call_output", "custom_tool_call_output":
            signals.pending.removeValue(forKey:id)
            signals.finished.insert(id)
        case "function_call", "custom_tool_call":
            let name = event.payload.name?.split(separator:".").last
            switch name {
            case "request_user_input", "requestUserInput": signals.pending[id] = .question
            case "request_permissions", "requestPermissions": signals.pending[id] = .permission
            default: break
            }
        default: break
        }
    }
}

