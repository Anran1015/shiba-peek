import Foundation
import Testing
@testable import ShibaPeek

struct DesktopIPCFrameCodecTests {
    @Test func decodesFragmentedFrame() throws {
        let frame = try DesktopIPCFrameDecoder.encode([
            "type": "broadcast",
            "method": "test"
        ])
        var decoder = DesktopIPCFrameDecoder()

        #expect(try decoder.append(frame.prefix(3)).isEmpty)
        let messages = try decoder.append(frame.dropFirst(3))

        #expect(messages.count == 1)
        #expect(messages.first?["method"] as? String == "test")
    }

    @Test func decodesMultipleFrames() throws {
        let first = try DesktopIPCFrameDecoder.encode(["id": 1])
        let second = try DesktopIPCFrameDecoder.encode(["id": 2])
        var decoder = DesktopIPCFrameDecoder()

        let messages = try decoder.append(first + second)

        #expect(messages.compactMap { $0["id"] as? Int } == [1, 2])
    }
}
