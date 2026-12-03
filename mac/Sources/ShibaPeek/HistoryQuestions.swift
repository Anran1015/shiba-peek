import Foundation

/// Only question IDs, slot counts and reply IDs leave the local SQLite projection.
struct HistoryQuestions {
    var calls: Set<String> = []
    var pending: Set<String> = []

    private struct Reply { let call: String; let slot: Int }
    private enum Range { case turn(String), after(Int) }

    static func read(thread: String, turn: String, from db: ReadOnlyDB) -> HistoryQuestions? {
        // A form can be answered in a fresh turn. Include its issuing turn so a
        // partial submission cannot hide the remaining slots or sibling forms.
        guard let currentReplies = replies(thread: thread, range: .turn(turn), from: db) else { return nil }
        var turns = Set([turn])
        for call in Set(currentReplies.map { $0.call }) {
            let found = db.rows("""
                SELECT i.turn_id FROM thread_items i JOIN thread_turns t
                ON t.thread_id=i.thread_id AND t.turn_id=i.turn_id
                WHERE i.thread_id=? AND i.item_id=? AND i.item_type='agentMessage'
                  AND t.status IN ('inProgress','completed') LIMIT 1
                """,bindings:[thread,call])
            if let original = found?.first?[0] { turns.insert(original) }
        }
        var counts: [String:Int] = [:]
        var firstOrdinal = Int.max
        for origin in turns {
            guard let asks = db.rows("""
                SELECT item_id, json_array_length(item_json,'$.questions'), rollout_ordinal
                FROM thread_items WHERE thread_id=? AND turn_id=? AND item_type='agentMessage'
                  AND json_type(item_json,'$.questions')='array' AND json_array_length(item_json,'$.questions')>0
                """, bindings:[thread,origin]) else { return nil }
            for ask in asks {
                guard let id = ask[0], let count = ask[1].flatMap(Int.init), let ordinal = ask[2].flatMap(Int.init) else { continue }
                counts[id] = count
                firstOrdinal = min(firstOrdinal,ordinal)
            }
        }
        guard !counts.isEmpty else { return HistoryQuestions() }
        guard let submissions = replies(thread:thread, range:.after(firstOrdinal), from:db) else { return nil }
        var answered: [String:Set<Int>] = [:]
        for reply in submissions {
            guard let count = counts[reply.call], (0..<count).contains(reply.slot) else { continue }
            answered[reply.call, default: []].insert(reply.slot)
        }
        return HistoryQuestions(calls:Set(counts.keys), pending:Set(counts.compactMap { call,count in
            (answered[call]?.count ?? 0) < count ? call : nil
        }))
    }

    private static func replies(thread: String, range: Range, from db: ReadOnlyDB) -> [Reply]? {
        let selector: String, value: String
        switch range {
        case .turn(let turn): selector = "i.turn_id=?2"; value = turn
        case .after(let ordinal): selector = "i.rollout_ordinal>CAST(?2 AS INTEGER)"; value = String(ordinal)
        }
        let begin = "<send_user_message_question_reply>", end = "</send_user_message_question_reply>"
        let sql = """
            WITH content AS (
              SELECT trim(json_extract(CASE WHEN c.type='object' THEN c.value END,'$.text'),char(9,10,13,32)) AS body
              FROM thread_items i, json_each(i.item_json,'$.content') c
              WHERE i.thread_id=?1 AND i.item_type='userMessage' AND \(selector)
            ), envelopes AS (
              SELECT substr(body,length(?3)+1,length(body)-length(?3)-length(?4)) AS payload FROM content
              WHERE substr(body,1,length(?3))=?3 AND substr(body,-length(?4))=?4
            ) SELECT json_extract(CASE WHEN response.type='object' THEN response.value END,'$.questionItemId')
              FROM envelopes, json_each(CASE WHEN json_valid(payload) THEN payload END) response
            """
        guard let rows = db.rows(sql,bindings:[thread,value,begin,end]) else { return nil }
        return rows.compactMap { row in
            guard let raw = row[0], let fields = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [Any],
                  fields.count == 3, fields[0] as? String == "request_user_input_async",
                  let call = fields[1] as? String, let slot = fields[2] as? Int else { return nil }
            return Reply(call:call,slot:slot)
        }
    }
}

/// The native client serializes its polls. Completed turns are only parsed when their projection advances.
final class QuestionCache {
    let activeTools = TurnRequestReader()
    private var entries: [String:(turn: String, revision: String, value: HistoryQuestions)] = [:]

    func read(thread: String, turn: String, revision: String?, from db: ReadOnlyDB) -> HistoryQuestions {
        if let revision, let saved = entries[thread], saved.turn == turn, saved.revision == revision { return saved.value }
        guard let value = HistoryQuestions.read(thread: thread, turn: turn, from: db) else { return HistoryQuestions() }
        if let revision { entries[thread] = (turn, revision, value) }
        return value
    }

    func retain(threads: Set<String>) { entries = entries.filter { threads.contains($0.key) } }
}

