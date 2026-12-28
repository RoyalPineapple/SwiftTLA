import Crypto
import Foundation
import SwiftTLA

enum BinaryGraphEvidenceError: Error {
    case invalid(String)
}

struct BinaryEvaluationFailure: Encodable {
    let code: UInt8
    let detail: String
    let integers: [Int]

    init(_ reason: NativeMachineEvaluationError) {
        switch reason {
        case .recursionDepthExceeded(let limit): self.init(1, integers: [limit])
        case .noMatchingCase: self.init(2)
        case .noSatisfyingChoice: self.init(4)
        case .collectionCardinalityOverflow(let operation, let operands):
            self.init(5, detail: operation.rawValue, integers: operands)
        case .powerSetTooLarge(let actual, let maximum): self.init(6, integers: [actual, maximum])
        case .nonEnumerableSequenceDomain: self.init(7)
        case .nonEnumerableIntegerDomain: self.init(8)
        case .integerOverflow(let operation, let operands):
            self.init(9, detail: operation.rawValue, integers: operands)
        case .divisionByZero: self.init(10)
        case .negativeModuloDivisor(let divisor): self.init(11, integers: [divisor])
        case .indexOutOfBounds(let index, let count): self.init(12, integers: [index, count])
        case .invalidSequenceDomain(let keys): self.init(13, integers: keys)
        case .emptySequence: self.init(14)
        case .functionArgumentOutsideDomain: self.init(15)
        case .tupleIndexOutsideDomain(let index): self.init(16, integers: [index])
        case .recordFieldUnavailable(let field): self.init(17, detail: field.formalString)
        case .invalidRandomSubsetCount(let count): self.init(18, integers: [count])
        case .emptyRandomElementDomain: self.init(19)
        case .nonEnumerableStringDomain: self.init(20)
        case .nonEnumerableKeyDomain: self.init(21)
        case .assertionFailed(let place, let message): self.init(22, detail: place + (message.isEmpty ? "" : ": " + message))
        }
    }

    private init(_ code: UInt8, detail: String = "", integers: [Int] = []) {
        self.code = code
        self.detail = detail
        self.integers = integers
    }

    static func read(from reader: inout BinaryGraphEvidenceReader) throws -> Self {
        let code = try reader.byte()
        let detail = try reader.string()
        guard let count = Int(exactly: try reader.uint32()) else {
            throw BinaryGraphEvidenceError.invalid("failure operand count")
        }
        let valid: Bool
        switch code {
        case 1, 11, 16, 18: valid = detail.isEmpty && count == 1
        // Code 3 belonged to the removed checking context. Keep all other wire codes stable.
        case 2, 4, 7, 8, 10, 14, 15, 19, 20: valid = detail.isEmpty && count == 0
        case 5: valid = NativeMachineEvaluationError.CollectionOperation(rawValue: detail) != nil && count == 2
        case 6, 12: valid = detail.isEmpty && count == 2
        case 9:
            if let operation = NativeMachineEvaluationError.IntegerOperation(rawValue: detail) {
                valid = operation == .negation ? count == 1
                    : operation == .summation ? count >= 2 : count == 2
            } else {
                valid = false
            }
        case 13: valid = detail.isEmpty
        case 17, 22: valid = count == 0
        default: valid = false
        }
        guard valid else { throw BinaryGraphEvidenceError.invalid("evaluation failure payload") }
        var integers: [Int] = []
        for _ in 0..<count {
            guard let value = Int(exactly: Int64(bitPattern: try reader.uint64())) else {
                throw BinaryGraphEvidenceError.invalid("failure operand")
            }
            integers.append(value)
        }
        return Self(code, detail: detail, integers: integers)
    }
}

struct BinaryGraphEvidenceWriter {
    private let handle: FileHandle
    private let compressor: Process?
    private let compressedOutput: FileHandle?
    /// Records accumulate here and leave in blocks of at least `blockSize` bytes: one write per block.
    private var buffer: [UInt8] = []
    private static let blockSize = 1_048_576
    private var digest = Crypto.SHA256()
    private(set) var states = 0
    private(set) var initials = 0
    private(set) var edges = 0
    private(set) var violations = 0
    private(set) var deadlocks = 0
    private(set) var reachability = 0

    init(to url: URL, caseID: String) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        if url.pathExtension == "gz" {
            let output = try FileHandle(forWritingTo: url)
            let pipe = Pipe()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
            process.arguments = ["-1", "-c"]
            process.standardInput = pipe
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do { try process.run() }
            catch {
                try? output.close()
                throw error
            }
            handle = pipe.fileHandleForWriting
            compressor = process
            compressedOutput = output
        } else {
            handle = try FileHandle(forWritingTo: url)
            compressor = nil
            compressedOutput = nil
        }
        buffer.reserveCapacity(Self.blockSize + 65_536)
        buffer.append(contentsOf: "STLAGRF2".utf8)
        byte(2)
        try string(caseID)
        try string("")
    }

    mutating func action(id: UInt32, name: String) throws {
        byte(1)
        uint32(id)
        try string(name)
        try string("")
        try flushIfNeeded()
    }

    mutating func state(id: UInt64, key: some Collection<UInt8>, initial: Bool, representative: [UInt8]? = nil) throws {
        guard CanonicalBinaryState.isView(key) == (representative != nil) else {
            throw BinaryGraphEvidenceError.invalid("view representative")
        }
        byte(2)
        uint64(id)
        byte(initial ? 1 : 0)
        try bytes(key)
        if let representative {
            guard !CanonicalBinaryState.isView(representative) else {
                throw BinaryGraphEvidenceError.invalid("complete representative")
            }
            byte(9)
            uint64(id)
            try bytes(representative)
        }
        states += 1
        if initial { initials += 1 }
        try flushIfNeeded()
    }

    mutating func edge(source: UInt64, action: UInt32, target: UInt64) throws {
        byte(3)
        uint64(source)
        uint32(action)
        uint64(target)
        edges += 1
        try flushIfNeeded()
    }

    mutating func invariantFailure(property: String, key: some Collection<UInt8>,
                                   predecessor: UInt64?, action: UInt32?, representative: [UInt8]? = nil) throws {
        guard CanonicalBinaryState.isView(key) == (representative != nil) else {
            throw BinaryGraphEvidenceError.invalid("view property representative")
        }
        byte(6)
        try string(property)
        try bytes(key)
        uint64(predecessor ?? UInt64.max)
        uint32(action ?? UInt32.max)
        if let representative {
            byte(10)
            try bytes(representative)
        }
        violations += 1
        try flushIfNeeded()
    }

    mutating func deadlock(state: UInt64) throws {
        byte(7)
        uint64(state)
        deadlocks += 1
        try flushIfNeeded()
    }

    mutating func reached(property: String, key: some Collection<UInt8>,
                          predecessor: UInt64?, action: UInt32?, representative: [UInt8]? = nil) throws {
        guard CanonicalBinaryState.isView(key) == (representative != nil) else {
            throw BinaryGraphEvidenceError.invalid("view property representative")
        }
        byte(8)
        try string(property)
        try bytes(key)
        uint64(predecessor ?? UInt64.max)
        uint32(action ?? UInt32.max)
        if let representative {
            byte(10)
            try bytes(representative)
        }
        reachability += 1
        try flushIfNeeded()
    }

    mutating func evaluationFailure(source: UInt64, action: UInt32,
        reason: NativeMachineEvaluationError) throws {
        let failure = BinaryEvaluationFailure(reason)
        guard let count = UInt32(exactly: failure.integers.count) else {
            throw BinaryGraphEvidenceError.invalid("failure operand count")
        }
        let integers = try failure.integers.map { value -> Int64 in
            guard let signed = Int64(exactly: value) else {
                throw BinaryGraphEvidenceError.invalid("failure operand")
            }
            return signed
        }
        byte(11)
        uint64(source)
        uint32(action)
        byte(failure.code)
        try string(failure.detail)
        uint32(count)
        for signed in integers {
            uint64(UInt64(bitPattern: signed))
        }
        try flushIfNeeded()
    }

    mutating func finish(completion: UInt8) throws {
        try flush()
        let hash = Data(digest.finalize())
        byte(255)
        uint64(UInt64(states))
        uint64(UInt64(initials))
        uint64(UInt64(edges))
        uint64(0)
        uint64(0)
        uint64(UInt64(violations))
        uint64(UInt64(deadlocks))
        uint64(UInt64(reachability))
        byte(completion)
        buffer.append(contentsOf: hash)
        try handle.writeEvidenceChunk(buffer)
        buffer.removeAll(keepingCapacity: true)
        try handle.close()
        if let compressor {
            compressor.waitUntilExit()
            try compressedOutput?.close()
            guard compressor.terminationStatus == 0 else {
                throw BinaryGraphEvidenceError.invalid("gzip compression failed")
            }
        }
    }

    mutating func close() {
        try? handle.close()
        if let compressor {
            compressor.waitUntilExit()
            try? compressedOutput?.close()
        }
    }

    private mutating func byte(_ value: UInt8) { buffer.append(value) }

    private mutating func uint32(_ value: UInt32) {
        buffer.append(UInt8(truncatingIfNeeded: value >> 24))
        buffer.append(UInt8(truncatingIfNeeded: value >> 16))
        buffer.append(UInt8(truncatingIfNeeded: value >> 8))
        buffer.append(UInt8(truncatingIfNeeded: value))
    }

    private mutating func uint64(_ value: UInt64) {
        uint32(UInt32(truncatingIfNeeded: value >> 32))
        uint32(UInt32(truncatingIfNeeded: value))
    }

    private mutating func string(_ value: String) throws {
        guard let length = UInt32(exactly: value.utf8.count) else {
            throw BinaryGraphEvidenceError.invalid("string length")
        }
        uint32(length)
        buffer.append(contentsOf: value.utf8)
    }

    private mutating func bytes<Bytes: Collection>(_ value: Bytes) throws where Bytes.Element == UInt8 {
        guard let length = UInt32(exactly: value.count) else {
            throw BinaryGraphEvidenceError.invalid("byte length")
        }
        uint32(length)
        buffer.append(contentsOf: value)
    }

    private mutating func flushIfNeeded() throws {
        if buffer.count >= Self.blockSize { try flush() }
    }

    private mutating func flush() throws {
        guard !buffer.isEmpty else { return }
        digest.update(data: buffer)
        try handle.writeEvidenceChunk(buffer)
        buffer.removeAll(keepingCapacity: true)
    }
}

// FileHandle can autorelease each Foundation I/O buffer on Darwin. Bound its lifetime to the transfer.
extension FileHandle {
    func readEvidenceChunk(upToCount count: Int) throws -> Data? {
        #if canImport(ObjectiveC)
        try autoreleasepool { try read(upToCount: count) }
        #else
        try read(upToCount: count)
        #endif
    }

    func writeEvidenceChunk<Bytes: DataProtocol>(_ data: Bytes) throws {
        #if canImport(ObjectiveC)
        try autoreleasepool { try write(contentsOf: data) }
        #else
        try write(contentsOf: data)
        #endif
    }
}

struct BinaryGraphEvidenceReader {
    private let handle: FileHandle
    private let decompressor: Process?
    private let fileSize: UInt64?
    private let digestPrefixLength: UInt64?
    private let checksumFooterLength: UInt64?
    private var digest = Crypto.SHA256()
    private var digestedBytes: UInt64 = 0
    private var digestTail = Data()
    private var buffer = Data()
    private var cursor = 0
    private(set) var offset: UInt64 = 0

    init(_ url: URL, checksumFooterLength: UInt64? = nil) throws {
        self.checksumFooterLength = checksumFooterLength
        if url.pathExtension == "gz" {
            let pipe = Pipe()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
            process.arguments = ["-d", "-c", url.path]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            handle = pipe.fileHandleForReading
            decompressor = process
            fileSize = nil
            digestPrefixLength = nil
        } else {
            handle = try FileHandle(forReadingFrom: url)
            decompressor = nil
            let length = UInt64(try handle.seekToEnd())
            fileSize = length
            if let checksumFooterLength {
                guard checksumFooterLength <= length else {
                    throw BinaryGraphEvidenceError.invalid("truncated footer")
                }
                digestPrefixLength = length - checksumFooterLength
            } else {
                digestPrefixLength = nil
            }
            try handle.seek(toOffset: 0)
        }
    }

    mutating func isAtEnd() throws -> Bool {
        if let fileSize { return offset == fileSize }
        guard buffer.count == cursor else { return false }
        let extra = try handle.readEvidenceChunk(upToCount: 1) ?? Data()
        guard extra.isEmpty else { return false }
        decompressor?.waitUntilExit()
        guard decompressor?.terminationStatus == 0 else {
            throw BinaryGraphEvidenceError.invalid("gzip decompression failed")
        }
        return true
    }

    mutating func byte() throws -> UInt8 {
        try ensure(1)
        let value = buffer[cursor]
        cursor += 1
        offset += 1
        return value
    }

    mutating func uint32() throws -> UInt32 {
        try ensure(4)
        let value = buffer.withUnsafeBytes {
            UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: cursor, as: UInt32.self))
        }
        cursor += 4
        offset += 4
        return value
    }

    mutating func uint16() throws -> UInt16 {
        try ensure(2)
        let value = buffer.withUnsafeBytes {
            UInt16(bigEndian: $0.loadUnaligned(fromByteOffset: cursor, as: UInt16.self))
        }
        cursor += 2
        offset += 2
        return value
    }

    mutating func uint64() throws -> UInt64 {
        try ensure(8)
        let value = buffer.withUnsafeBytes {
            UInt64(bigEndian: $0.loadUnaligned(fromByteOffset: cursor, as: UInt64.self))
        }
        cursor += 8
        offset += 8
        return value
    }

    mutating func bytes(_ count: Int) throws -> Data {
        guard count >= 0,
              fileSize.map({ UInt64(count) <= $0 - offset }) ?? true else {
            throw BinaryGraphEvidenceError.invalid("record length")
        }
        try ensure(count)
        let result = Data(buffer[cursor..<(cursor + count)])
        cursor += count
        offset += UInt64(count)
        return result
    }

    mutating func string() throws -> String {
        let count = try Int(uint32())
        guard let value = String(data: try bytes(count), encoding: .utf8) else {
            throw BinaryGraphEvidenceError.invalid("UTF-8 string")
        }
        return value
    }

    mutating func close() {
        try? handle.close()
        if let decompressor {
            if decompressor.isRunning { decompressor.terminate() }
            decompressor.waitUntilExit()
        }
    }

    mutating func sha256Prefix(endingAt offset: UInt64) throws -> Data {
        let prefixLength = digestPrefixLength ?? checksumFooterLength.flatMap { footer in
            self.offset >= footer ? self.offset - footer : nil
        }
        guard prefixLength == offset, digestedBytes == offset else {
            throw BinaryGraphEvidenceError.invalid("checksum prefix")
        }
        return Data(digest.finalize())
    }

    private mutating func ensure(_ count: Int) throws {
        guard fileSize.map({ UInt64(count) <= $0 - offset }) ?? true else {
            throw BinaryGraphEvidenceError.invalid("truncated record")
        }
        while buffer.count - cursor < count {
            if cursor > 0 {
                buffer.removeSubrange(0..<cursor)
                cursor = 0
            }
            let chunk = try handle.readEvidenceChunk(upToCount: max(1_048_576, count - buffer.count)) ?? Data()
            guard !chunk.isEmpty else { throw BinaryGraphEvidenceError.invalid("truncated record") }
            if let digestPrefixLength, digestedBytes < digestPrefixLength {
                let length = Int(min(UInt64(chunk.count), digestPrefixLength - digestedBytes))
                digest.update(data: chunk.prefix(length))
                digestedBytes += UInt64(length)
            } else if fileSize == nil, let checksumFooterLength {
                digestTail.append(chunk)
                if digestTail.count > Int(checksumFooterLength) {
                    let length = digestTail.count - Int(checksumFooterLength)
                    digest.update(data: digestTail.prefix(length))
                    digestedBytes += UInt64(length)
                    digestTail.removeSubrange(0..<length)
                }
            }
            buffer.append(chunk)
        }
    }
}

struct BinaryEdgeWriter {
    private let handle: FileHandle
    private var buffer = Data()

    init(_ url: URL) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: url)
        buffer.reserveCapacity(1_048_576)
    }

    mutating func append(source: UInt64, action: UInt32, target: UInt64) throws {
        guard let source = UInt32(exactly: source), let target = UInt32(exactly: target) else {
            throw BinaryGraphEvidenceError.invalid("compact edge identity")
        }
        uint32(source)
        uint32(action)
        uint32(target)
        if buffer.count >= 1_048_576 { try flush() }
    }

    mutating func close() throws {
        try flush()
        try handle.close()
    }

    private mutating func uint32(_ value: UInt32) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { buffer.append(contentsOf: $0) }
    }

    private mutating func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.writeEvidenceChunk(buffer)
        buffer.removeAll(keepingCapacity: true)
    }
}

struct BinaryStateWriter {
    private let handle: FileHandle
    private var buffer = Data()

    init(_ url: URL) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: url)
        buffer.reserveCapacity(1_048_576)
    }

    mutating func append(key: Data, id: UInt64, sortKey: UInt64) throws {
        guard let length = UInt32(exactly: key.count) else {
            throw BinaryGraphEvidenceError.invalid("state key length")
        }
        var bigEndianLength = length.bigEndian
        withUnsafeBytes(of: &bigEndianLength) { buffer.append(contentsOf: $0) }
        buffer.append(key)
        var bigEndianID = id.bigEndian
        withUnsafeBytes(of: &bigEndianID) { buffer.append(contentsOf: $0) }
        var bigEndianSortKey = sortKey.bigEndian
        withUnsafeBytes(of: &bigEndianSortKey) { buffer.append(contentsOf: $0) }
        if buffer.count >= 1_048_576 { try flush() }
    }

    mutating func close() throws {
        try flush()
        try handle.close()
    }

    private mutating func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.writeEvidenceChunk(buffer)
        buffer.removeAll(keepingCapacity: true)
    }
}
