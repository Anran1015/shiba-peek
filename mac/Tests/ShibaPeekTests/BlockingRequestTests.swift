import Foundation
import Testing
@testable import ShibaPeek

struct BlockingRequestTests {
    @Test func tailsOnlyExplicitRequestsInTheActiveTurnAndCorrelatesResults() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = home.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:home) }
        let log = folder.appendingPathComponent("turn.jsonl")
        func event(_ type:String,_ call:String,_ name:String) throws -> Data {
            var bytes = try JSONSerialization.data(withJSONObject:["type":"response_item","payload":["type":type,"call_id":call,"name":name]])
            bytes.append(10); return bytes
        }
        let previous = try event("function_call","old","request_user_input")
        try previous.write(to:log)
        let writer = try FileHandle(forWritingTo:log)
        defer { try? writer.close() }; try writer.seekToEnd()
        let reader = TurnRequestReader()
        func snapshot() -> TurnRequests { reader.read(thread:"t",turn:"current",path:log.path,start:UInt64(previous.count),home:home) }
        try writer.write(contentsOf:event("function_call","ordinary","exec_command"))
        #expect(snapshot().pending.isEmpty)
        let ask = try event("function_call","q","request_user_input")
        try writer.write(contentsOf:ask.dropLast(4)); #expect(snapshot().pending.isEmpty)
        try writer.write(contentsOf:ask.suffix(4)); #expect(snapshot().pending["q"] == .question)
        try writer.write(contentsOf:event("function_call","p","request_permissions"))
        try writer.write(contentsOf:event("function_call_output","ordinary",""))
        #expect(snapshot().pending.count == 2)
        try writer.write(contentsOf:event("function_call_output","q","")); #expect(snapshot().pending["p"] == .permission)
        try writer.write(contentsOf:event("function_call_output","p","")); #expect(snapshot().pending.isEmpty)
        #expect(snapshot().finished.contains("q"))
    }
}

