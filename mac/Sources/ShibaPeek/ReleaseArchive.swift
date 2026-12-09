import Foundation

/// The official archive is a small, single-disk ZIP containing one regular app bundle.
/// Validate both filename tables before the system extractor sees any path.
enum ReleaseArchive {
    enum Invalid: LocalizedError {
        case layout
        var errorDescription: String? { "安装包的 ZIP 结构或路径无效。" }
    }

    static func validate(_ data: Data) throws {
        guard data.count >= 22, data.count <= ReleaseInstaller.zipLimit else { throw Invalid.layout }
        func u16(_ i: Int) -> Int { Int(data[i]) | Int(data[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        // Accept timestamp/ownership metadata written by ditto, zip and common ZIP producers.
        // Alternative pathname, link, ZIP64 or platform-specific overrides need another parser.
        func validExtras(_ range: Range<Int>) -> Bool {
            var i = range.lowerBound
            while i < range.upperBound {
                guard i + 4 <= range.upperBound, [0x5455, 0x5855, 0x7855, 0x7875, 0x000a].contains(u16(i)) else { return false }
                i += 4 + u16(i + 2)
            }
            return i == range.upperBound
        }
        // ZIP comments may include the EOCD magic, so also check the claimed end of the record.
        guard let end = stride(from: data.count - 22, through: max(0, data.count - 65_557), by: -1).first(where: {
            u32($0) == 0x06054b50 && $0 + 22 + u16($0 + 20) == data.count
        }) else { throw Invalid.layout }
        let count = u16(end + 10), start = u32(end + 16)
        guard u16(end + 4) == 0, u16(end + 6) == 0, u16(end + 8) == count,
              (1...10_000).contains(count), start + u32(end + 12) == end else { throw Invalid.layout }

        var position = start, expanded = 0
        var names = Set<String>()
        var records = [Range<Int>]()
        for _ in 0..<count {
            guard position + 46 <= end, u32(position) == 0x02014b50 else { throw Invalid.layout }
            let flags = u16(position + 8), method = u16(position + 10)
            let compressed = u32(position + 20), size = u32(position + 24)
            let length = u16(position + 28), nameStart = position + 46
            let next = nameStart + length + u16(position + 30) + u16(position + 32)
            let local = u32(position + 42), mode = u32(position + 38) >> 16
            guard flags & 0x2061 == 0, method == 0 || method == 8, u16(position + 34) == 0,
                  length > 0, length <= 2048, next <= end, size <= ReleaseInstaller.zipLimit,
                  local + 30 <= start, u32(local) == 0x04034b50, u16(local + 6) == flags,
                  u16(local + 8) == method, u16(local + 26) == length else { throw Invalid.layout }
            let localName = local + 30
            let body = localName + length + u16(local + 28)
            var recordEnd = body + compressed
            guard recordEnd <= start, validExtras((localName + length)..<body),
                  validExtras((nameStart + length)..<(nameStart + length + u16(position + 30))) else { throw Invalid.layout }
            let bytes = data[nameStart..<(nameStart + length)]
            guard bytes == data[localName..<(localName + length)], let name = String(bytes: bytes, encoding: .utf8),
                  !name.contains("\\"), !name.contains(":"), !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw Invalid.layout }
            let directory = name.hasSuffix("/")
            let path = directory ? String(name.dropLast()) : name
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.first == "Shiba Peek.app" || parts.first == "__MACOSX",
                  parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  names.insert(path.precomposedStringWithCanonicalMapping.lowercased()).inserted,
                  mode & 0o6000 == 0, mode & 0o170000 == 0 || mode & 0o170000 == (directory ? 0o040000 : 0o100000) else { throw Invalid.layout }
            expanded += size
            guard expanded <= 512 * 1024 * 1024 else { throw Invalid.layout }
            if flags & 8 == 0 {
                guard u32(local + 14) == u32(position + 16), u32(local + 18) == compressed,
                      u32(local + 22) == size else { throw Invalid.layout }
            } else {
                if recordEnd + 4 <= start && u32(recordEnd) == 0x08074b50 { recordEnd += 4 }
                guard recordEnd + 12 <= start, u32(recordEnd) == u32(position + 16),
                      u32(recordEnd + 4) == compressed, u32(recordEnd + 8) == size else { throw Invalid.layout }
                recordEnd += 12
            }
            records.append(local..<recordEnd)
            position = next
        }
        guard position == end, names.contains("shiba peek.app/contents/info.plist"),
              names.contains("shiba peek.app/contents/macos/shibapeek") else { throw Invalid.layout }
        // Reject unlisted local records, overlapping records and ambiguous ZIP readers' views.
        var previousEnd = 0
        for record in records.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            guard record.lowerBound == previousEnd else { throw Invalid.layout }
            previousEnd = record.upperBound
        }
        guard previousEnd == start else { throw Invalid.layout }
    }
}
