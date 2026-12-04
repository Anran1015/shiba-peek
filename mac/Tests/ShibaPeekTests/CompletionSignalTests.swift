import Foundation
import SQLite3
import Testing
@testable import ShibaPeek

struct CompletionSignalTests {
    private let epoch = 1_800_000_000
    private func db(_ dir: URL, _ file: String, _ sql: String) throws {
        var handle: OpaquePointer?
        try #require(sqlite3_open(dir.appendingPathComponent(file).path,&handle) == SQLITE_OK)
        defer { sqlite3_close(handle) }
        try #require(sqlite3_exec(handle,sql,nil,nil,nil) == SQLITE_OK)
    }

    @Test func nativeRecoversImmediatelyReadAndOvertakenSuccessesWithoutReplayingAllHistory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let thread=UUID().uuidString, other=UUID().uuidString, child=UUID().uuidString
        try db(dir,"state_5.sqlite","""
            CREATE TABLE threads(id TEXT PRIMARY KEY, title TEXT, cwd TEXT, archived INT, attached_thread_parent_id TEXT, agent_path TEXT, updated_at INT);
            INSERT INTO threads VALUES('\(thread)','real',NULL,0,NULL,NULL,1),('\(other)','old unread',NULL,0,NULL,NULL,3),('\(child)','sidecar',NULL,0,'\(thread)',NULL,2);
            """)
        let hist="thread_history_1.sqlite"
        try db(dir,hist,"""
            CREATE TABLE thread_turns(thread_id TEXT,turn_id TEXT,status TEXT,started_at INTEGER,completed_at INTEGER,rollout_ordinal INTEGER,rollout_end_ordinal INTEGER);
            CREATE TABLE thread_history_projection_state(thread_id TEXT PRIMARY KEY,next_rollout_ordinal INT);
            INSERT INTO thread_history_projection_state VALUES('\(thread)',50),('\(other)',20),('\(child)',9);
            INSERT INTO thread_turns VALUES
            ('\(thread)','before','completed',\(epoch-80),\(epoch-60),1,3),
            ('\(thread)','first','completed',\(epoch-20),\(epoch+1),5,7),
            ('\(thread)','second','completed',\(epoch*1000),\(epoch*1000+1200),10,11),
            ('\(thread)','bad','failed',\(epoch),\(epoch+2),12,13),
            ('\(thread)','cancel','cancelled',\(epoch),\(epoch+2),14,15),
            ('\(thread)','interrupted','interrupted',\(epoch),\(epoch+2),16,17),
            ('\(thread)','now','inProgress',\(epoch+2),NULL,18,NULL),
            ('\(other)','old','completed',\(epoch-90),\(epoch-60),1,5),
            ('\(child)','child-turn','completed',\(epoch),\(epoch+1),1,3);
            """)
        let flags="{\"version\":1,\"unreadByIdentity\":{\"test\":{\"local:test\":[\"\(other)\"]}}}"
        try db(dir,".codex-global-state.sqlite","CREATE TABLE settings(scope TEXT,key TEXT,value TEXT); INSERT INTO settings VALUES('global','electron-thread-read-state-v1','\(flags)');")
        let begin=Date(timeIntervalSince1970:Double(epoch)), cache=NativeCompletionScan()
        func read(at secs: Int) throws -> [CodexThreadActivity] {
            try #require(NativeStateMonitor.read(home:dir,completedSince:begin,scan:cache,now:begin.addingTimeInterval(Double(secs)))?.threads)
        }
        let live=try read(at:10)
        #expect(live.contains { $0.id == thread && $0.status == .running })
        #expect(Set(live.compactMap(\.completionTurnID)) == ["first","second","old"])
        #expect(live.first { $0.completionTurnID == "second" }?.turnCompletedAt == begin.addingTimeInterval(1.2))
        _ = try read(at:400) // delayed polling retains the prior poll's overlap
        #expect(Set(try read(at:402).compactMap(\.completionTurnID)) == ["old"])
        try db(dir,hist,"""
            INSERT INTO thread_turns VALUES('\(thread)','late','completed',\(epoch+2),\(epoch+3),17,51);
            UPDATE thread_history_projection_state SET next_rollout_ordinal=52 WHERE thread_id='\(thread)';
            """)
        let late=try read(at:403)
        #expect(Set(late.compactMap(\.completionTurnID)) == ["old","late"])
        #expect(Set(try read(at:404).compactMap(\.completionTurnID)) == ["old"])
        #expect(NativeStateMonitor.read(home:dir)?.threads.allSatisfy { $0.status != .awaitingReview || $0.id == other } == true)
    }

    @Test func recoverableHistoryAndFlaggedChatsCanBeOlderThanTheLiveCatalogPage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let unread = UUID().uuidString, recentSuccess = UUID().uuidString
        try db(dir,"state_5.sqlite","""
            CREATE TABLE threads(id TEXT PRIMARY KEY,title TEXT,cwd TEXT,archived INT,attached_thread_parent_id TEXT,agent_path TEXT,updated_at INT);
            WITH RECURSIVE seq(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM seq WHERE i<501)
            INSERT INTO threads SELECT printf('10000000-0000-0000-0000-%012d',i),'noise',NULL,0,NULL,NULL,1000+i FROM seq;
            INSERT INTO threads VALUES('\(unread)','unread',NULL,0,NULL,NULL,1),('\(recentSuccess)','recent',NULL,0,NULL,NULL,2);
            """)
        try db(dir,"thread_history_1.sqlite","""
            CREATE TABLE thread_turns(thread_id TEXT,turn_id TEXT,status TEXT,started_at INTEGER,completed_at INTEGER,rollout_ordinal INTEGER);
            INSERT INTO thread_turns VALUES('\(unread)','flag','completed',\(epoch-1000),\(epoch-10),1),('\(recentSuccess)','history','completed',\(epoch-2),\(epoch+1),1);
            """)
        let flags="{\"version\":1,\"unreadByIdentity\":{\"test\":{\"local:test\":[\"\(unread)\"]}}}"
        try db(dir,".codex-global-state.sqlite","CREATE TABLE settings(scope TEXT,key TEXT,value TEXT); INSERT INTO settings VALUES('global','electron-thread-read-state-v1','\(flags)');")
        let rows = try #require(NativeStateMonitor.read(home:dir,completedSince:Date(timeIntervalSince1970:Double(epoch))))
        #expect(Set(rows.threads.compactMap(\.completionTurnID)) == ["history","flag"])
    }

    @Test func pendingQuestionOnCompletedTurnIsNeverPublishedAsSimultaneousSuccess() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let t=UUID().uuidString
        try db(dir,"state_5.sqlite","CREATE TABLE threads(id TEXT,title TEXT,cwd TEXT,archived INT,attached_thread_parent_id TEXT,agent_path TEXT,updated_at INT); INSERT INTO threads VALUES('\(t)','Q',NULL,0,NULL,NULL,1);")
        let hist="thread_history_1.sqlite"
        try db(dir,hist,"""
            CREATE TABLE thread_turns(thread_id TEXT,turn_id TEXT,status TEXT,started_at INTEGER,completed_at INTEGER,rollout_ordinal INTEGER);
            CREATE TABLE thread_items(thread_id TEXT,turn_id TEXT,item_type TEXT,item_id TEXT,item_json TEXT,rollout_ordinal INT);
            INSERT INTO thread_turns VALUES('\(t)','q','completed',\(epoch),\(epoch+10),1);
            INSERT INTO thread_items VALUES('\(t)','q','agentMessage','question-call','{"questions":[{"title":"q"}]}',3);
            """)
        let since=Date(timeIntervalSince1970:Double(epoch))
        let initial=try #require(NativeStateMonitor.read(home:dir,completedSince:since))
        #expect(initial.threads.map(\.status) == [.awaitingFeedback])
        try db(dir,hist,"INSERT INTO thread_turns VALUES('\(t)','followup','inProgress',\(epoch+11),NULL,6);")
        let following=try #require(NativeStateMonitor.read(home:dir,completedSince:since))
        #expect(following.threads.map(\.status) == [.running])
    }

    @Test func ipcKeepsTurnIdentityAcrossReadRerunsAndReconnectWithoutInventingSuccess() throws {
        let begin=Date(timeIntervalSince1970:5)
        let projection=CodexActivityProjection(completedSince:begin,now:{ begin.addingTimeInterval(2) })
        var revision=0
        func send(_ turns:[String:[String:Any]], unread:Bool=false, flags:[String]=[]) {
            revision += 1
            let state:[String:Any]=["title":"Name", "threadRuntimeStatus":["type":flags.isEmpty ? "idle":"active","activeFlags":flags],
                                    "hasUnreadTurn":unread,"turnHistory":["history":["entitiesByKey":turns]]]
            _=projection.apply(method:"thread-stream-state-changed",params:["conversationId":"chat","change":["type":"snapshot","revision":revision,"conversationState":state]])
        }
        let old:[String:Any]=["status":"completed","turnStartedAtMs":1000,"turnCompletedAtMs":2000]
        let observed:[String:Any]=["status":"inProgress","turnStartedAtMs":3000,"items":[]]
        send(["old":old,"t1":observed]);projection.retainUnreadActivities()
        // A replayed previous revision cannot overwrite this stream's snapshot.
        let done:[String:Any]=["status":"completed","turnStartedAtMs":3000]
        let next:[String:Any]=["status":"inProgress","turnStartedAtMs":7000,"items":[]]
        send(["old":old,"t1":done,"t2":next]);send(["old":old,"t1":done,"t2":next])
        let stale=projection.apply(method:"thread-stream-state-changed",params:["conversationId":"chat","change":["type":"snapshot","revision":1,"conversationState":["hasUnreadTurn":true]]])
        if case .ignored=stale {} else { Issue.record("Expected stale snapshot to be ignored") }
        #expect(projection.activities.map(\.status).contains(.running))
        let success=try #require(projection.activities.first { $0.status == .awaitingReview })
        #expect(success.completionTurnID == "t1" && success.turnCompletedAt == begin.addingTimeInterval(2))
        _=projection.apply(method:"thread-read-state-changed",params:["conversationId":"chat","hasUnreadTurn":false]);projection.retainUnreadActivities()
        #expect(projection.activities.compactMap(\.completionTurnID) == ["t1"])
        for status in ["interrupted","failed","cancelled","canceled"] {
            send(["t2":["status":status,"turnStartedAtMs":7000]],unread:true)
            #expect(projection.activities.compactMap(\.completionTurnID) == ["t1"])
            #expect(projection.activities.first?.status == .needsReview)
        }
        send(["t2":["status":"completed","turnStartedAtMs":7000,"turnCompletedAtMs":8100]],flags:["waitingOnUserInput"])
        #expect(projection.activities.first?.status == .awaitingFeedback)
        #expect(projection.activities.compactMap(\.completionTurnID) == ["t1"])
        send(["t2":["status":"completed","turnStartedAtMs":7000,"turnCompletedAtMs":8100]])
        #expect(Set(projection.activities.compactMap(\.completionTurnID)) == ["t1","t2"])
        #expect(projection.activities(includingNativeCompletions:[success]).count == 2)
    }
}
