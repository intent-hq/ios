import Foundation
import Testing

nonisolated enum DiagnosticZIPTestReader {
    private typealias Field = (offset: Int, width: Int)

    nonisolated private enum EndRecord {
        static let length = 22
        static let signatureValue = 0x06054b50
        static let signature: Field = (0, 4)
        static let diskNumber: Field = (4, 2)
        static let directoryDisk: Field = (6, 2)
        static let diskEntryCount: Field = (8, 2)
        static let entryCount: Field = (10, 2)
        static let directorySize: Field = (12, 4)
        static let directoryOffset: Field = (16, 4)
        static let commentLength: Field = (20, 2)
    }

    nonisolated private enum DirectoryHeader {
        static let length = 46
        static let signatureValue = 0x02014b50
        static let signature: Field = (0, 4)
        static let flags: Field = (8, 2)
        static let compression: Field = (10, 2)
        static let checksum: Field = (16, 4)
        static let compressedSize: Field = (20, 4)
        static let uncompressedSize: Field = (24, 4)
        static let nameLength: Field = (28, 2)
        static let extraLength: Field = (30, 2)
        static let commentLength: Field = (32, 2)
        static let diskStart: Field = (34, 2)
        static let externalAttributes: Field = (38, 4)
        static let localOffset: Field = (42, 4)
    }

    nonisolated private enum LocalHeader {
        static let length = 30
        static let signatureValue = 0x04034b50
        static let signature: Field = (0, 4)
        static let flags: Field = (6, 2)
        static let compression: Field = (8, 2)
        static let checksum: Field = (14, 4)
        static let compressedSize: Field = (18, 4)
        static let uncompressedSize: Field = (22, 4)
        static let nameLength: Field = (26, 2)
        static let extraLength: Field = (28, 2)
    }

    private static let expectedEntryCount = 2
    private static let utf8NameFlag = 0x0800
    private static let bitsPerByte = 8
    private static let crcPolynomial: UInt32 = 0xedb88320

    static func extract(_ data: Data) throws -> [String: Data] {
        let end = data.count - EndRecord.length
        try #require(end >= 0)
        try #require(integer(data, end, EndRecord.signature) == EndRecord.signatureValue)
        try #require(integer(data, end, EndRecord.diskNumber) == 0)
        try #require(integer(data, end, EndRecord.directoryDisk) == 0)
        try #require(integer(data, end, EndRecord.diskEntryCount) == expectedEntryCount)
        try #require(integer(data, end, EndRecord.entryCount) == expectedEntryCount)
        try #require(integer(data, end, EndRecord.commentLength) == 0)
        let size = try #require(integer(data, end, EndRecord.directorySize))
        var cursor = try #require(integer(data, end, EndRecord.directoryOffset))
        try #require(cursor + size == end)
        let directoryStart = cursor
        var nextLocal = 0
        var entries: [String: Data] = [:]
        for _ in 0..<expectedEntryCount {
            try #require(integer(data, cursor, DirectoryHeader.signature) == DirectoryHeader.signatureValue)
            try #require(integer(data, cursor, DirectoryHeader.flags) == utf8NameFlag)
            try #require(integer(data, cursor, DirectoryHeader.compression) == 0)
            let checksum = try #require(integer(data, cursor, DirectoryHeader.checksum))
            let length = try #require(integer(data, cursor, DirectoryHeader.compressedSize))
            try #require(integer(data, cursor, DirectoryHeader.uncompressedSize) == length)
            let nameLength = try #require(integer(data, cursor, DirectoryHeader.nameLength))
            try #require(integer(data, cursor, DirectoryHeader.extraLength) == 0)
            try #require(integer(data, cursor, DirectoryHeader.commentLength) == 0)
            try #require(integer(data, cursor, DirectoryHeader.diskStart) == 0)
            try #require(integer(data, cursor, DirectoryHeader.externalAttributes) == 0)
            let local = try #require(integer(data, cursor, DirectoryHeader.localOffset))
            try #require(local == nextLocal)
            let nameData = try bytes(data, cursor + DirectoryHeader.length, nameLength)
            let name = try #require(String(data: nameData, encoding: .utf8))
            try #require(entries[name] == nil)
            try #require(integer(data, local, LocalHeader.signature) == LocalHeader.signatureValue)
            try #require(integer(data, local, LocalHeader.flags) == utf8NameFlag)
            try #require(integer(data, local, LocalHeader.compression) == 0)
            try #require(integer(data, local, LocalHeader.checksum) == checksum)
            try #require(integer(data, local, LocalHeader.compressedSize) == length)
            try #require(integer(data, local, LocalHeader.uncompressedSize) == length)
            try #require(integer(data, local, LocalHeader.nameLength) == nameLength)
            try #require(integer(data, local, LocalHeader.extraLength) == 0)
            try #require(try bytes(data, local + LocalHeader.length, nameLength) == nameData)
            let payload = try bytes(data, local + LocalHeader.length + nameLength, length)
            try #require(Int(crc32(payload)) == checksum)
            entries[name] = payload
            nextLocal = local + LocalHeader.length + nameLength + length
            cursor += DirectoryHeader.length + nameLength
        }
        try #require(nextLocal == directoryStart)
        try #require(cursor == end)
        try #require(Set(entries.keys) == ["events.jsonl", "metadata.json"])
        return entries
    }

    private static func integer(_ data: Data, _ base: Int, _ field: Field) -> Int? {
        let offset = base + field.offset
        guard offset >= 0, offset <= data.count, field.width <= data.count - offset else { return nil }
        return (0..<field.width).reduce(0) { $0 | Int(data[offset + $1]) << ($1 * bitsPerByte) }
    }

    private static func bytes(_ data: Data, _ start: Int, _ length: Int) throws -> Data {
        try #require(start >= 0 && length >= 0 && start <= data.count && length <= data.count - start)
        return data.subdata(in: start..<(start + length))
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var value = UInt32.max
        for byte in data {
            value ^= UInt32(byte)
            for _ in 0..<bitsPerByte {
                let lowBit = value & 1
                value >>= 1
                if lowBit != 0 { value ^= crcPolynomial }
            }
        }
        return ~value
    }
}
