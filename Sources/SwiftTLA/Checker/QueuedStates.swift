import Foundation

/// The states a search has admitted and not yet expanded, first in first out.
///
/// A machine that writes its state compactly (`_QueuedStateCoding`) is kept as bytes in large chunks. Past
/// `memoryCeiling` bytes held in memory, each further full chunk goes to a file and comes back when the search reaches
/// it, so the queue's memory stays bounded however many states wait. A machine without the codec, or a state whose value
/// has no compact form, is kept whole.
struct QueuedStates<Machine: StateMachine> {
    /// One record of the byte stream: how the state that follows is kept.
    private enum Record: UInt8 { case encoded = 0, whole = 1 }

    private enum Chunk {
        case memory([UInt8])
        case file(URL)
    }

    static var chunkBytes: Int { 4 << 20 }

    private let coding: (any _QueuedStateCoding.Type)?
    private let memoryCeiling: Int
    private let spillDirectory: URL
    /// Whether each decoded state is compared with the state that was queued. For tests of the codec only.
    private let verifies: Bool
    private var template: Machine?
    private var writer = _QueuedStateWriter(strings: _QueuedStrings())
    private let readStrings = _QueuedStrings()
    private var tail: [UInt8] = []
    private var sealed: [Chunk] = []
    private var sealedStart = 0
    private var head: [UInt8] = []
    private var headPosition = 0
    private var wholeMachines: [Machine] = []
    private var wholeStart = 0
    private var verification: [Machine.Snapshot] = []
    private var verificationStart = 0
    private var spilledFiles = 0

    private(set) var count = 0
    /// Bytes of queued states now in memory and on disk, and the most each has held.
    private(set) var memoryBytes = 0
    private(set) var diskBytes = 0
    private(set) var peakMemoryBytes = 0
    private(set) var peakDiskBytes = 0
    private(set) var encodedStates = 0
    private(set) var encodedBytes = 0
    private(set) var wholeStates = 0

    init(memoryCeiling: Int? = nil, verifies: Bool? = nil) {
        coding = Machine.self as? any _QueuedStateCoding.Type
        let environment = ProcessInfo.processInfo.environment
        self.memoryCeiling = memoryCeiling
            ?? environment["SWIFTTLA_QUEUE_MEMORY_MB"].flatMap(Int.init).map { $0 << 20 } ?? (1 << 30)
        self.verifies = verifies ?? (environment["SWIFTTLA_QUEUE_VERIFY"] == "1")
        spillDirectory = URL(fileURLWithPath: environment["SWIFTTLA_QUEUE_DIRECTORY"] ?? NSTemporaryDirectory())
            .appendingPathComponent("swifttla-queue-\(ProcessInfo.processInfo.processIdentifier)-\(UInt64.random(in: 0...UInt64.max))")
        tail.reserveCapacity(Self.chunkBytes + 4096)
    }

    mutating func append(_ machine: Machine) {
        count += 1
        if template == nil { template = machine }
        if verifies { verification.append(machine.snapshot) }
        if let coded = machine as? any _QueuedStateCoding {
            let known = writer.strings.count
            do {
                try coded._encodeQueuedState(into: &writer)
                encodedStates += 1
                encodedBytes += writer.bytes.count + 1
                tail.append(Record.encoded.rawValue)
                tail.append(contentsOf: writer.bytes)
                writer.reset()
                sealIfFull()
                return
            } catch {
                // The reader never sees this write, so it must not learn its strings either.
                writer.strings.forget(after: known)
                writer.reset()
            }
        }
        tail.append(Record.whole.rawValue)
        wholeMachines.append(machine)
        wholeStates += 1
        sealIfFull()
    }

    mutating func removeFirst() throws -> Machine {
        if headPosition >= head.count { try loadNextChunk() }
        count -= 1
        guard let kind = Record(rawValue: head[headPosition]) else { throw _QueuedStateDecodingError.malformed }
        headPosition += 1
        let machine: Machine
        switch kind {
        case .whole:
            machine = wholeMachines[wholeStart]
            wholeStart += 1
            if wholeStart >= 4096 && wholeStart * 2 >= wholeMachines.count {
                wholeMachines.removeFirst(wholeStart)
                wholeStart = 0
            }
        case .encoded:
            guard let coded = template as? any _QueuedStateCoding else { throw _QueuedStateDecodingError.malformed }
            var reader = _QueuedStateReader(bytes: head, position: headPosition, strings: readStrings)
            machine = try Self.decode(coded, from: &reader)
            headPosition = reader.position
        }
        if headPosition >= head.count { releaseHead() }
        if verifies {
            let expected = verification[verificationStart]
            verificationStart += 1
            guard machine.snapshot == expected, let template, machine.hasSameConfiguration(as: template) else {
                throw QueuedStateMismatch(expected: String(describing: expected), decoded: String(describing: machine.snapshot))
            }
        }
        return machine
    }

    private static func decode(_ coded: some _QueuedStateCoding, from reader: inout _QueuedStateReader) throws -> Machine {
        try coded._decodingQueuedState(from: &reader) as! Machine
    }

    private mutating func sealIfFull() {
        guard tail.count >= Self.chunkBytes else { return }
        sealTail()
    }

    private mutating func sealTail() {
        let bytes = tail
        tail = []
        tail.reserveCapacity(Self.chunkBytes + 4096)
        if memoryBytes + bytes.count > memoryCeiling, let url = try? spill(bytes) {
            sealed.append(.file(url))
            diskBytes += bytes.count
            peakDiskBytes = max(peakDiskBytes, diskBytes)
        } else {
            sealed.append(.memory(bytes))
            memoryBytes += bytes.count
            peakMemoryBytes = max(peakMemoryBytes, memoryBytes)
        }
    }

    private mutating func spill(_ bytes: [UInt8]) throws -> URL {
        if spilledFiles == 0 { try FileManager.default.createDirectory(at: spillDirectory, withIntermediateDirectories: true) }
        let url = spillDirectory.appendingPathComponent("chunk-\(spilledFiles)")
        spilledFiles += 1
        try Data(bytes).write(to: url)
        return url
    }

    private mutating func loadNextChunk() throws {
        if sealedStart == sealed.count {
            guard !tail.isEmpty else { throw _QueuedStateDecodingError.malformed }
            sealTail()
        }
        switch sealed[sealedStart] {
        case .memory(let bytes):
            head = bytes
            memoryBytes -= bytes.count
        case .file(let url):
            head = [UInt8](try Data(contentsOf: url))
            diskBytes -= head.count
            try? FileManager.default.removeItem(at: url)
        }
        sealed[sealedStart] = .memory([])
        sealedStart += 1
        if sealedStart >= 1024 && sealedStart * 2 >= sealed.count {
            sealed.removeFirst(sealedStart)
            sealedStart = 0
        }
        headPosition = 0
    }

    private mutating func releaseHead() {
        head = []
        headPosition = 0
    }

    var statistics: String {
        let perState = encodedStates == 0 ? 0 : Double(encodedBytes) / Double(encodedStates)
        return "queue: \(encodedStates) states encoded, \(String(format: "%.1f", perState)) bytes each, \(wholeStates) kept whole; "
            + "peak \(peakMemoryBytes >> 20) MB in memory, \(peakDiskBytes >> 20) MB on disk\n"
    }

    func removeSpillDirectory() {
        guard spilledFiles > 0 else { return }
        try? FileManager.default.removeItem(at: spillDirectory)
    }
}

struct QueuedStateMismatch: Error, CustomStringConvertible {
    let expected: String
    let decoded: String
    var description: String { "queued state changed in the compact queue:\nqueued  \(expected)\ndecoded \(decoded)" }
}
