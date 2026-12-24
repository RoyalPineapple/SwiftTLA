import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// The states a search has admitted and not yet expanded, first in first out.
///
/// States wait as Swift values. Once the process passes `memoryCeiling`, `ExplorationControl` takes its
/// `startSpilling` step, and every state queued after that waits on disk instead: written compactly
/// (`_QueuedStateCoding`) into chunks, each read back when the search reaches it. The states already in memory stay there,
/// so the queue is always the values in memory followed by the states on disk. A machine without the codec, or a state
/// whose value has no compact form, waits whole in memory even while spilling.
struct QueuedStates<Machine: StateMachine> {
    /// One record of the byte stream: how the state that follows is kept.
    private enum Record: UInt8 { case encoded = 0, whole = 1 }

    static var chunkBytes: Int { 4 << 20 }
    /// The resident size is read once per this many queued states.
    private static var memoryCheckInterval: Int { 4096 }

    /// The resident bytes past which the search spills. Half the physical memory unless `SWIFTTLA_QUEUE_MEMORY_MB` says
    /// otherwise, so an ordinary check never spills; zero spills from the first expanded state, for tests.
    let memoryCeiling: Int
    private let spillDirectory: URL
    /// A taken state is cleared at once, so its storage goes back before the array is compacted.
    private var memory: [Machine?] = []
    private var memoryStart = 0
    private var spilled = Spilled()
    private var untilMemoryCheck = 0

    /// States queued in memory and on disk.
    var count: Int { memory.count - memoryStart + spilled.count }

    init(memoryCeiling: Int? = nil) {
        let environment = ProcessInfo.processInfo.environment
        self.memoryCeiling = memoryCeiling
            ?? environment["SWIFTTLA_QUEUE_MEMORY_MB"].flatMap(Int.init).map { $0 << 20 }
            ?? Int(clamping: ProcessInfo.processInfo.physicalMemory / 2)
        spillDirectory = URL(fileURLWithPath: environment["SWIFTTLA_QUEUE_DIRECTORY"] ?? NSTemporaryDirectory())
            .appendingPathComponent("swifttla-queue-\(ProcessInfo.processInfo.processIdentifier)-\(UInt64.random(in: 0...UInt64.max))")
    }

    /// Whether the process has passed the ceiling. Reads the resident size only once per `memoryCheckInterval` calls.
    mutating func passedMemoryCeiling() -> Bool {
        guard untilMemoryCheck == 0 else {
            untilMemoryCheck -= 1
            return false
        }
        untilMemoryCheck = Self.memoryCheckInterval - 1
        guard memoryCeiling > 0 else { return true }
        return (Self.residentBytes() ?? 0) > memoryCeiling
    }

    mutating func append(_ machine: Machine, toDisk: Bool) throws {
        if toDisk, try spilled.append(machine, in: spillDirectory) { return }
        precondition(spilled.isEmpty, "a state kept in memory after the queue started spilling would leave out of order")
        memory.append(machine)
    }

    mutating func removeFirst(fromDisk: Bool) throws -> Machine {
        if memoryStart < memory.count {
            guard !fromDisk else { throw _QueuedStateDecodingError.malformed }
            guard let machine = memory[memoryStart] else { throw _QueuedStateDecodingError.malformed }
            memory[memoryStart] = nil
            memoryStart += 1
            if memoryStart >= 65_536 && memoryStart * 2 >= memory.count {
                memory.removeFirst(memoryStart)
                memoryStart = 0
            }
            return machine
        }
        guard fromDisk else { throw _QueuedStateDecodingError.malformed }
        return try spilled.removeFirst()
    }

    /// States that waited on disk, and the most bytes on disk at once.
    var spilledStates: Int { spilled.spilledStates }
    var peakDiskBytes: Int { spilled.peakBytesOnDisk }
    var statistics: String { spilled.statistics }

    func removeSpillDirectory() { spilled.removeFiles(in: spillDirectory) }

    private static func residentBytes() -> Int? {
        #if os(Linux)
        guard let text = try? String(contentsOfFile: "/proc/self/statm", encoding: .utf8) else { return nil }
        let fields = text.split(separator: " ")
        guard fields.count > 1, let pages = Int(fields[1]) else { return nil }
        return pages * Int(sysconf(Int32(_SC_PAGESIZE)))
        #elseif canImport(Darwin)
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.resident_size) : nil
        #else
        return nil
        #endif
    }

    /// The states on disk: full chunks in files, the chunk being written, and the chunk being read.
    private struct Spilled {
        private var coding: (any _QueuedStateCoding)?
        private var writer = _QueuedStateWriter(strings: _QueuedStrings())
        private let readStrings = _QueuedStrings()
        private var tail: [UInt8] = []
        private var files: [URL] = []
        private var filesStart = 0
        private var head: [UInt8] = []
        private var headPosition = 0
        private var writtenFiles = 0
        private(set) var count = 0
        private var bytesOnDisk = 0
        private(set) var peakBytesOnDisk = 0
        private(set) var spilledStates = 0
        private var encodedBytes = 0

        var isEmpty: Bool { count == 0 }

        /// Writes the state into the chunk being filled. False when the state has no compact form.
        mutating func append(_ machine: Machine, in directory: URL) throws -> Bool {
            guard let coded = machine as? any _QueuedStateCoding else { return false }
            if coding == nil { coding = coded }
            let known = writer.strings.count
            do {
                try coded._encodeQueuedState(into: &writer)
            } catch {
                // The reader never sees this write, so it must not learn its strings either.
                writer.strings.forget(after: known)
                writer.reset()
                return false
            }
            tail.append(Record.encoded.rawValue)
            tail.append(contentsOf: writer.bytes)
            encodedBytes += writer.bytes.count + 1
            writer.reset()
            count += 1
            spilledStates += 1
            if tail.count >= QueuedStates.chunkBytes { try writeTail(in: directory) }
            return true
        }

        mutating func removeFirst() throws -> Machine {
            if headPosition >= head.count { try readNextChunk() }
            guard head[headPosition] == Record.encoded.rawValue, let coding else { throw _QueuedStateDecodingError.malformed }
            var reader = _QueuedStateReader(bytes: head, position: headPosition + 1, strings: readStrings)
            let machine = try Self.decode(coding, from: &reader)
            headPosition = reader.position
            if headPosition >= head.count {
                head = []
                headPosition = 0
            }
            count -= 1
            return machine
        }

        private static func decode(_ coded: some _QueuedStateCoding, from reader: inout _QueuedStateReader) throws -> Machine {
            guard let machine = try coded._decodingQueuedState(from: &reader) as? Machine else {
                throw _QueuedStateDecodingError.malformed
            }
            return machine
        }

        private mutating func writeTail(in directory: URL) throws {
            if writtenFiles == 0 { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
            let url = directory.appendingPathComponent("chunk-\(writtenFiles)")
            writtenFiles += 1
            try Data(tail).write(to: url)
            bytesOnDisk += tail.count
            peakBytesOnDisk = max(peakBytesOnDisk, bytesOnDisk)
            files.append(url)
            tail = []
        }

        private mutating func readNextChunk() throws {
            guard filesStart < files.count else {
                // The search caught up with the chunk being written.
                guard !tail.isEmpty else { throw _QueuedStateDecodingError.malformed }
                head = tail
                tail = []
                headPosition = 0
                return
            }
            let url = files[filesStart]
            head = [UInt8](try Data(contentsOf: url))
            headPosition = 0
            bytesOnDisk -= head.count
            try? FileManager.default.removeItem(at: url)
            filesStart += 1
            if filesStart >= 1024 && filesStart * 2 >= files.count {
                files.removeFirst(filesStart)
                filesStart = 0
            }
        }

        var statistics: String {
            let perState = spilledStates == 0 ? 0 : Double(encodedBytes) / Double(spilledStates)
            return "queue: \(spilledStates) states spilled, \(String(format: "%.1f", perState)) bytes each; "
                + "peak \(peakBytesOnDisk >> 20) MB on disk\n"
        }

        func removeFiles(in directory: URL) {
            guard writtenFiles > 0 else { return }
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
