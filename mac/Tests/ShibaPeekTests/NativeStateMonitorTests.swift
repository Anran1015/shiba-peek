import Foundation
import SQLite3
import Testing
@testable import ShibaPeek

struct NativeStateMonitorTests {
    @Test func databaseStatusReadFlagsAndHooksAgree() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let active = "00000000-0000-0000-0000-000000000001"
        let done = "00000000-0000-0000-0000-000000000002"
        let failed = "00000000-0000-0000-0000-000000000003"
        let child = "00000000-0000-0000-0000-000000000004"
        let now = Int(Date().timeIntervalSince1970)
        try create(home, "state_5.sqlite", """
        CREATE TABLE threads(id TEXT,title TEXT,cwd TEXT,archived INT,attached_thread_parent_id TEXT,agent_path TEXT,updated_at INT);
        INSERT INTO threads VALUES('\(active)','Active','/tmp',0,NULL,NULL,\(now));
        INSERT INTO threads VALUES('\(done)','Done','/tmp',0,NULL,NULL,\(now));
        INSERT INTO threads VALUES('\(failed)','Failed','/tmp',0,NULL,NULL,\(now));
        INSERT INTO threads VALUES('\(child)','Child','/tmp',0,'\(active)','/root/child',\(now));
        """)
        try create(home, "thread_history_1.sqlite", """
        CREATE TABLE thread_turns(thread_id TEXT,status TEXT,started_at INT,completed_at INT,rollout_ordinal INT);
        INSERT INTO thread_turns VALUES('\(active)','inProgress',\(now),NULL,1);
        INSERT INTO thread_turns VALUES('\(done)','completed',\(now-60),\(now),1);
        INSERT INTO thread_turns VALUES('\(failed)','failed',\(now-60),\(now),1);
        INSERT INTO thread_turns VALUES('\(child)','inProgress',\(now),NULL,1);
        """)
        let readState = "{\"version\":1,\"unreadByIdentity\":{\"test\":{\"local:test\":[\"\(done)\",\"\(failed)\"]}}}"
        try create(home, ".codex-global-state.sqlite", """
        CREATE TABLE settings(scope TEXT,key TEXT,value TEXT);
        INSERT INTO settings VALUES('global','electron-thread-read-state-v1','\(readState)');
        """)
        let events = home.appendingPathComponent("shiba-peek/events")
        try FileManager.default.createDirectory(at: events, withIntermediateDirectories: true)
        let bytes = try JSONSerialization.data(withJSONObject: ["updated_at": now, "pending": ["call-a": "approval"]])
        try bytes.write(to: events.appendingPathComponent(active + ".json"))
        let snapshot = try #require(NativeStateMonitor.read(home: home))
        #expect(snapshot.threads.count == 3)
        #expect(snapshot.threads.first(where: { $0.id == active })?.status == .awaitingApproval)
        #expect(snapshot.threads.first(where: { $0.id == done })?.status == .awaitingReview)
        #expect(snapshot.threads.first(where: { $0.id == failed })?.status == .needsReview)
        #expect(snapshot.hooksObserved)
        // Migrate old no-ID state on first read, without waiting for another hook.
        try JSONSerialization.data(withJSONObject: ["updated_at": now, "pending": ["mcp__codex_app__send_message_to_thread": "approval"]]).write(to: events.appendingPathComponent(active + ".json"))
        #expect(NativeStateMonitor.read(home: home)?.threads.first { $0.id == active }?.status == .running)
        try JSONSerialization.data(withJSONObject: ["updated_at": now, "pending": ["request-1": "approval"], "approval_calls": ["request-1"]]).write(to: events.appendingPathComponent(active + ".json"))
        #expect(NativeStateMonitor.read(home: home)?.threads.first { $0.id == active }?.status == .awaitingApproval)
        try bytes.write(to: events.appendingPathComponent(active + ".json"))

        try create(home, "state_5.sqlite", "ALTER TABLE threads ADD COLUMN name TEXT; UPDATE threads SET title='  ',name='审批用的聊天' WHERE id='\(active)';")
        let named = try #require(NativeStateMonitor.read(home: home)?.threads.first { $0.id == active })
        #expect(named.title == "审批用的聊天" && named.status == .awaitingApproval)
        try create(home, "state_5.sqlite", "UPDATE threads SET name=NULL WHERE id='\(active)';")
        #expect(NativeStateMonitor.read(home: home)?.threads.first { $0.id == active }?.displayTitle == L10n.text("未命名任务", "Untitled task"))
        // A missing database must fail without creating one as a side effect.
        #expect(NativeStateMonitor.read(home: home.appendingPathComponent("absent")) == nil)
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("absent").path))
    }
    @Test func questionsNeedNoHookAndOnlyMatchingAnswersClearEachSlot() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let thread = UUID().uuidString
        let now = Int(Date().timeIntervalSince1970)
        try create(home, "state_5.sqlite", """
        CREATE TABLE threads(id TEXT,title TEXT,cwd TEXT,archived INT,attached_thread_parent_id TEXT,agent_path TEXT,updated_at INT);
        INSERT INTO threads VALUES('\(thread)','q','/tmp',0,NULL,NULL,\(now));
        """)
        let file = "thread_history_1.sqlite"
        try create(home,file,"""
        CREATE TABLE thread_turns(thread_id TEXT,turn_id TEXT,status TEXT,started_at INT,completed_at INT,rollout_ordinal INT);
        CREATE TABLE thread_items(thread_id TEXT,turn_id TEXT,item_type TEXT,item_id TEXT,item_json TEXT,rollout_ordinal INT);
        CREATE TABLE thread_history_projection_state(thread_id TEXT,next_rollout_ordinal INT);
        INSERT INTO thread_turns VALUES('\(thread)','t','inProgress',\(now),NULL,0);
        INSERT INTO thread_history_projection_state VALUES('\(thread)',1);
        """)
        let cache = QuestionCache()
        func status() -> CodexActivityStatus? { NativeStateMonitor.read(home: home, questions: cache)?.threads.first?.status }
        var ordinal = 0
        var itemTurn = "t"
        func insert(_ kind: String, _ id: String, _ object: [String:Any]) throws {
            ordinal += 1
            let json = String(decoding: try JSONSerialization.data(withJSONObject: object),as: UTF8.self).replacingOccurrences(of:"'",with:"''")
            try create(home,file,"INSERT INTO thread_items VALUES('\(thread)','\(itemTurn)','\(kind)','\(id)','\(json)',\(ordinal)); UPDATE thread_history_projection_state SET next_rollout_ordinal=\(ordinal+1);")
        }
        func reply(_ call:String,_ slot:Int) throws {
            let key = String(decoding: try JSONSerialization.data(withJSONObject:["request_user_input_async",call,slot]),as:UTF8.self)
            let json = String(decoding: try JSONSerialization.data(withJSONObject:[["questionItemId":key,"answer":"test"]]),as:UTF8.self)
            try insert("userMessage",UUID().uuidString,["content":[["type":"text","text":"<send_user_message_question_reply>\n"+json+"\n</send_user_message_question_reply>\n"]]])
        }
        #expect(status() == .running)
        try insert("agentMessage","call-a",["questions":[["title":"a"],["title":"b"]]])
        #expect(status() == .awaitingFeedback)
        let events=home.appendingPathComponent("shiba-peek/events")
        try FileManager.default.createDirectory(at:events, withIntermediateDirectories:true)
        func hook(_ pending: [String:String], turn:String = "t") throws {
            try JSONSerialization.data(withJSONObject:["updated_at":now,"turn_id":turn,"pending":pending]).write(to: events.appendingPathComponent(thread+".json"))
        }
        try hook(["call-other":"approval"],turn:"previous")
        #expect(status() == .awaitingFeedback)
        try hook(["call-approve":"approval","call-a":"inputAsync"])
        #expect(status() == .awaitingApproval)
        try hook(["call-a":"inputAsync"])
        try reply("call-b",0); try reply("call-a",0); try reply("call-a",0)
        #expect(status() == .awaitingFeedback)
        try insert("userMessage","bad",["content":[["type":"text","text":"<send_user_message_question_reply>not json</send_user_message_question_reply>\n"]]])
        #expect(status() == .awaitingFeedback)
        try create(home,file,"UPDATE thread_turns SET status='completed';")
        #expect(status() == .awaitingFeedback)
        itemTurn = "followup"
        try create(home,file,"INSERT INTO thread_turns VALUES('\(thread)','followup','inProgress',\(now),NULL,100);")
        try reply("call-a",0)
        #expect(status() == .awaitingFeedback)
        try reply("call-a",1)
        #expect(status() == .running)
        try create(home,file,"DELETE FROM thread_turns WHERE turn_id='followup';")
        itemTurn = "t"
        #expect(status() == nil)
        try create(home,file,"UPDATE thread_turns SET status='inProgress';")
        #expect(status() == .running)
        try insert("agentMessage","new",["questions":[["title":"q"]]])
        try create(home,file,"UPDATE thread_turns SET status='interrupted';")
        #expect(status() == nil)
    }

    private func create(_ home: URL, _ name: String, _ sql: String) throws {
        var db: OpaquePointer?
        #expect(sqlite3_open(home.appendingPathComponent(name).path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }
}
