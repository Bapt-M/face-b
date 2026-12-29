import Foundation

/// Reads the last value of some keys in a LevelDB folder, without opening it as a database: the application that owns
/// it holds the lock. Files are only read. Anything unexpected makes the entry, or the file, be skipped.
enum LevelDB {
    struct Entry: Equatable {
        var sequence: UInt64
        /// `nil` when the key was deleted.
        var value: Data?
    }

    static func latest(in directory: URL, where isWanted: (Data) -> Bool) -> [Data: Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var result: [Data: Entry] = [:]
        func add(_ key: Data, _ sequence: UInt64, _ value: Data?) {
            guard isWanted(key), result[key].map({ $0.sequence < sequence }) ?? true else { return }
            result[key] = Entry(sequence: sequence, value: value)
        }
        for file in files {
            guard ["ldb", "sst", "log"].contains(file.pathExtension), let data = try? Data(contentsOf: file) else { continue }
            if file.pathExtension == "log" {
                readLog([UInt8](data), add)
            } else {
                readTable([UInt8](data), add)
            }
        }
        return result
    }

    typealias Add = (_ key: Data, _ sequence: UInt64, _ value: Data?) -> Void

    // MARK: Table files

    static func readTable(_ bytes: [UInt8], _ add: Add) {
        guard bytes.count >= 48 else { return }
        var footer = Reader(bytes, from: bytes.count - 48)
        guard footer.varint() != nil, footer.varint() != nil, let index = footer.handle(),
            let handles = block(bytes, index)
        else { return }
        eachEntry(handles) { _, value in
            var reader = Reader(Array(value))
            guard let handle = reader.handle(), let entries = block(bytes, handle) else { return }
            eachEntry(entries) { key, value in
                guard key.count >= 8 else { return }
                let tag = key.suffix(8).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                add(Data(key.dropLast(8)), tag >> 8, tag & 0xFF == 1 ? Data(value) : nil)
            }
        }
    }

    private static func block(_ bytes: [UInt8], _ handle: (offset: Int, size: Int)) -> [UInt8]? {
        let (end, overflow) = handle.offset.addingReportingOverflow(handle.size)
        guard !overflow, handle.offset >= 0, handle.size >= 0, end < bytes.count else { return nil }
        let raw = Array(bytes[handle.offset..<end])
        switch bytes[end] {
        case 0: return raw
        case 1: return Snappy.decompress(raw)
        default: return nil
        }
    }

    private static func eachEntry(_ block: [UInt8], _ body: (_ key: [UInt8], _ value: ArraySlice<UInt8>) -> Void) {
        guard block.count >= 4 else { return }
        var tail = Reader(block, from: block.count - 4)
        guard let restarts = tail.integer(4), restarts < block.count / 4 else { return }
        let end = block.count - 4 - 4 * Int(restarts)
        var reader = Reader(block), key: [UInt8] = []
        while reader.position < end {
            guard let shared = reader.count(), let added = reader.count(), let size = reader.count(),
                shared <= key.count, let suffix = reader.bytes(added), let value = reader.bytes(size)
            else { return }
            key = Array(key[..<shared] + suffix)
            body(key, value)
        }
    }

    // MARK: Log files

    static func readLog(_ bytes: [UInt8], _ add: Add) {
        let blockSize = 32768
        var position = 0
        var record: [UInt8] = []
        while position + 7 <= bytes.count {
            let left = blockSize - position % blockSize
            if left < 7 {
                position += left
                continue
            }
            let size = Int(bytes[position + 4]) | Int(bytes[position + 5]) << 8, kind = bytes[position + 6]
            let start = position + 7
            guard size <= left - 7, start + size <= bytes.count else { return }
            if kind == 1 || kind == 2 { record = [] }
            record += bytes[start..<start + size]
            position = start + size
            if kind == 1 || kind == 4 { readBatch(record, add) }
        }
    }

    private static func readBatch(_ record: [UInt8], _ add: Add) {
        var reader = Reader(record)
        guard let first = reader.integer(8), let count = reader.integer(4) else { return }
        for i in 0..<count {
            guard let kind = reader.integer(1), let keySize = reader.count(), let key = reader.bytes(keySize) else { return }
            if kind == 1 {
                guard let size = reader.count(), let value = reader.bytes(size) else { return }
                add(Data(key), first &+ i, Data(value))
            } else {
                add(Data(key), first &+ i, nil)
            }
        }
    }

    struct Reader {
        private let data: [UInt8]
        private(set) var position: Int

        init(_ data: [UInt8], from position: Int = 0) { (self.data, self.position) = (data, position) }

        mutating func varint() -> UInt64? {
            var result: UInt64 = 0
            for shift in stride(from: UInt64(0), to: 64, by: 7) {
                guard position < data.count else { return nil }
                let byte = data[position]
                position += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte < 0x80 { return result }
            }
            return nil
        }

        mutating func count() -> Int? { varint().flatMap { Int(exactly: $0) } }

        mutating func handle() -> (offset: Int, size: Int)? {
            guard let offset = count(), let size = count() else { return nil }
            return (offset, size)
        }

        mutating func bytes(_ count: Int) -> ArraySlice<UInt8>? {
            guard count >= 0, count <= data.count - position else { return nil }
            defer { position += count }
            return data[position..<position + count]
        }

        mutating func integer(_ size: Int) -> UInt64? {
            bytes(size)?.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        }
    }
}

enum Snappy {
    private static let limit = 64 << 20

    static func decompress(_ input: [UInt8]) -> [UInt8]? {
        var reader = LevelDB.Reader(input)
        guard let size = reader.count(), size <= limit else { return nil }
        var output: [UInt8] = []
        output.reserveCapacity(size)
        while reader.position < input.count {
            guard let tag = reader.integer(1).map(Int.init) else { return nil }
            var length = tag >> 2, offset = 0
            switch tag & 3 {
            case 0:
                if length >= 60 {
                    guard let long = reader.integer(length - 59) else { return nil }
                    length = Int(long)
                }
                guard length < size, let literal = reader.bytes(length + 1) else { return nil }
                output += literal
                continue
            case 1:
                guard let low = reader.integer(1) else { return nil }
                (length, offset) = ((tag >> 2) & 7 + 4, (tag >> 5) << 8 | Int(low))
            case 2:
                guard let far = reader.integer(2) else { return nil }
                (length, offset) = (length + 1, Int(far))
            default:
                guard let far = reader.integer(4) else { return nil }
                (length, offset) = (length + 1, Int(far))
            }
            guard offset > 0, offset <= output.count, output.count + length <= size else { return nil }
            for _ in 0..<length { output.append(output[output.count - offset]) }
        }
        return output.count == size ? output : nil
    }
}
