import Foundation
import SQLite3
import Testing
@testable import ShibaPeek

struct CopilotActivityReaderTests {
    private final class Fixture {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let id = UUID().uuidString.lowercased()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var path: URL { home.appendingPathComponent("session-state/" + id + "/events.jsonl") }
        func stamp(_ offset: Int) -> String {
            start.addingTimeInterval(Double(offset)).ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        }
        init() throws {
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: path)
            try sql("""
                CREATE TABLE sessions(id TEXT,title TEXT,is_running INT,was_interrupted INT,updated_at TEXT,execution_location TEXT, archived_at TEXT);
                CREATE TABLE activity_items(id INTEGER PRIMARY KEY,session_id TEXT,activity_type TEXT,created_at TEXT);
                INSERT INTO sessions VALUES('\(id)','Desktop title',1,0,'\(stamp(0))','local',NULL);
                """)
        }
        deinit { try? FileManager.default.removeItem(at: home) }
        func sql(_ statement: String) throws {
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            guard sqlite3_open(home.appendingPathComponent("data.db").path, &db) == SQLITE_OK,
                  sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        }
        func bytes(_ data: Data) throws {
            let handle = try FileHandle(forWritingTo: path)
            defer { try? handle.close() }
            try handle.seekToEnd(); try handle.write(contentsOf: data)
        }
        func event(_ type: String, _ at: Int, _ data: [String: Any] = [:], child: Bool = false) throws {
            var event: [String: Any] = ["id": UUID().uuidString, "timestamp": stamp(at), "type": type, "data": data]
            if child { event["agentId"] = "child" }
            try bytes(try JSONSerialization.data(withJSONObject: event) + Data([10]))
        }
        func activity(_ kind: String, _ at: Int) throws {
            try sql("INSERT INTO activity_items(session_id,activity_type,created_at) VALUES('\(id)','\(kind)','\(stamp(at))')")
        }
    }

    @Test func ordinaryReplyRequiresMatchingTurnAndAppIdle() async throws {
        let f = try Fixture(), reader = CopilotActivityReader(home: f.home)
        try f.event("user.message", 1, ["interactionId": "user-1", "content": "private prompt"])
        #expect(await reader.snapshot(completedSince: f.start)?.map(\.status) == [.running])
        try f.event("assistant.message", 2, ["turnId": "a", "phase": "commentary", "toolRequests": [], "content": "private reply"])
        try f.event("assistant.turn_end", 3, ["turnId": "a"])
        try f.activity("agent_idle", 4); try f.sql("UPDATE sessions SET is_running=0")
        #expect(await reader.snapshot(completedSince: f.start)?.isEmpty == true)
        try f.event("assistant.message", 4, ["turnId": "internal", "toolRequests": [["name": "tool", "arguments": "private"]]])
        try f.event("assistant.turn_end", 4, ["turnId": "internal"])
        #expect(await reader.snapshot(completedSince: f.start)?.isEmpty == true)
        try f.event("assistant.message", 5, ["turnId": "b", "phase": "final_answer", "toolRequests": []])
        try f.event("assistant.turn_end", 6, ["turnId": "wrong"])
        #expect(await reader.snapshot(completedSince: f.start)?.isEmpty == true)
        try f.event("assistant.turn_end", 7, ["turnId": "b"])
        #expect(await reader.snapshot(completedSince: f.start)?.isEmpty == true)
        try f.activity("agent_idle", 8)
        let rows = try #require(await reader.snapshot(completedSince: f.start))
        #expect(rows.count == 1 && rows[0].status == .awaitingReview && rows[0].completionTurnID == "user-1")
        #expect(rows.first?.title == "Desktop title" && rows.first?.cwd == nil && rows.first?.work == nil)
        try f.event("user.message", 9, ["interactionId": "user-2"]); try f.sql("UPDATE sessions SET is_running=1")
        #expect(await reader.snapshot(completedSince: f.start)?.map(\.status) == [.awaitingReview, .running])
        try f.event("session.task_complete", 10, ["success": true]); try f.sql("UPDATE sessions SET is_running=0")
        #expect(await reader.snapshot(completedSince: f.start)?.first?.completionTurnID == "user-2")
        #expect(await reader.snapshot(completedSince: f.start.addingTimeInterval(11))?.isEmpty == true)
    }

    @Test func unresolvedRequestsUseIDsAndRespectCurrentLifecycle() async throws {
        let f = try Fixture(), reader = CopilotActivityReader(home: f.home)
        try f.event("user.message", 1, ["interactionId": "user"])
        try f.event("permission.requested", 2, ["requestId": "a"])
        try f.event("permission.requested", 3, ["requestId": "b"])
        try f.event("permission.completed", 4, ["requestId": "a"])
        try f.event("tool.execution_start", 5, ["toolName": "ask_user", "toolCallId": "ignored"], child: true)
        #expect(await reader.snapshot(completedSince: f.start)?.first?.status == .awaitingApproval)
        try f.event("permission.completed", 6, ["requestId": "b"])
        try f.event("tool.execution_start", 7, ["toolName": "ask_user", "toolCallId": "ask"])
        try f.event("tool.execution_complete", 8, ["toolCallId": "unrelated"])
        try f.activity("agent_asking", 8); try f.sql("UPDATE sessions SET is_running=0")
        #expect(await reader.snapshot(completedSince: f.start)?.first?.status == .awaitingFeedback)
        try f.event("abort", 9); try f.event("session.task_complete", 10, ["success": true])
        #expect(await reader.snapshot(completedSince: f.start)?.isEmpty == true)
        try f.event("user.message", 11, ["interactionId": "later"]); try f.event("session.error", 12)
        #expect(await reader.snapshot(completedSince: f.start)?.isEmpty == true)
        try f.activity("agent_error", 13)
        #expect(await reader.snapshot(completedSince: f.start)?.first?.status == .needsReview)
        try f.event("user.message", 14, ["interactionId": "next"])
        #expect(await reader.snapshot(completedSince: f.start)?.isEmpty == true)
    }

    @Test func unsupportedSourcePartialWritesRotationAndFiltering() async throws {
        let f = try Fixture(), reader = CopilotActivityReader(home: f.home)
        let other = UUID().uuidString.lowercased()
        try f.sql("""
          INSERT INTO sessions VALUES('\(other)','cloud',1,0,'\(f.stamp(0))','cloud',NULL);
          INSERT INTO sessions VALUES('not-an-id','bad',1,0,'\(f.stamp(0))','local',NULL);
          INSERT INTO sessions VALUES('\(UUID().uuidString)','archived',1,0,'\(f.stamp(0))','local','x');
          """)
        try f.event("user.message", 1, ["interactionId": "user"])
        let partial = Data("{\"type\":\"permission.requested\",\"timestamp\":\"\(f.stamp(2))\",\"data\":{\"requestId\":\"wait\"}}".utf8)
        try f.bytes(partial)
        #expect(await reader.snapshot(completedSince: f.start)?.map(\.status) == [.running])
        try f.bytes(Data([10])); #expect(await reader.snapshot(completedSince: f.start)?.first?.status == .awaitingApproval)
        try Data().write(to: f.path, options: .atomic)
        #expect(await reader.snapshot(completedSince: f.start)?.first?.status == .running)
        try f.sql("DROP TABLE activity_items"); #expect(await reader.snapshot(completedSince: f.start) == nil)
        #expect(CopilotActivityReader.sessionURL(for: f.id)?.absoluteString == "ghapp://sessions/" + f.id)
        #expect(CopilotActivityReader.sessionURL(for: f.id + "?unsafe") == nil)
    }
}
