import Foundation

enum DesktopIPCFrameError: LocalizedError {
    case invalidLength(Int)
    case invalidMessage
    case messageTooLarge(Int)

    var errorDescription: String? {
        switch self {
        case .invalidLength(let length):
            return "非法 IPC 帧长度：\(length)"
        case .invalidMessage:
            return "IPC 消息不是 JSON 对象"
        case .messageTooLarge(let length):
            return "IPC 消息过大：\(length) 字节"
        }
    }
}

struct DesktopIPCFrameDecoder {
    private static let maximumFrameSize = 256 * 1024 * 1024
    private var buffer = Data()

    mutating func append(_ data: Data) throws -> [[String: Any]] {
        buffer.append(data)
        var messages: [[String: Any]] = []

        while buffer.count >= MemoryLayout<UInt32>.size {
            let length = Int(buffer[0])
                | Int(buffer[1]) << 8
                | Int(buffer[2]) << 16
                | Int(buffer[3]) << 24

            guard length > 0, length <= Self.maximumFrameSize else {
                throw DesktopIPCFrameError.invalidLength(length)
            }

            let frameLength = MemoryLayout<UInt32>.size + length
            guard buffer.count >= frameLength else {
                break
            }

            let payload = buffer.subdata(
                in: MemoryLayout<UInt32>.size..<frameLength
            )
            buffer.removeSubrange(0..<frameLength)

            let object = try JSONSerialization.jsonObject(with: payload)
            guard let message = object as? [String: Any] else {
                throw DesktopIPCFrameError.invalidMessage
            }
            messages.append(message)
        }

        return messages
    }

    mutating func reset() {
        buffer.removeAll(keepingCapacity: false)
    }

    static func encode(_ message: [String: Any]) throws -> Data {
        guard JSONSerialization.isValidJSONObject(message) else {
            throw DesktopIPCFrameError.invalidMessage
        }

        let payload = try JSONSerialization.data(withJSONObject: message)
        guard payload.count <= maximumFrameSize else {
            throw DesktopIPCFrameError.messageTooLarge(payload.count)
        }

        var length = UInt32(payload.count).littleEndian
        var frame = Data(bytes: &length, count: MemoryLayout<UInt32>.size)
        frame.append(payload)
        return frame
    }
}
