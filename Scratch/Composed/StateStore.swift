import Foundation
#if canImport(Darwin)
import Darwin
#endif
@testable import SwiftTLA

/// Every state the composed Checker has found, by number, for expanding, confirming moves and printing traces.
///
/// States live as Swift values until the process passes `memoryCeiling`. The edge then tells the Checker, which
/// decides that every state found after that waits on disk (`onDisk` on `admitted` and `expand`). Those are written
/// compactly (`_QueuedStateCoding`) into chunk files, kept until the run ends, and found by an index from number to
/// byte offset. A machine without the codec, or a state whose value has no compact form, stays whole in memory.
/// This is storage only: it decides nothing.
struct StateStore<Machine: StateMachine> {
    /// The resident size is read once per this many states.
    private static var memoryCheckInterval: Int { 4096 }

    /// The resident bytes past which the edge reports memory passed. Half the physical memory unless
    /// `SWIFTTLA_QUEUE_MEMORY_MB` says otherwise, so an ordinary check never spills; zero passes at the first state.
    let memoryCeiling: Int
    /// The size of a chunk file: 4 MB, or `SWIFTTLA_QUEUE_CHUNK_BYTES`, so a small run can still read from many files.
    let chunkBytes: Int
    private var untilMemoryCheck = 0
    private var reportedPassing = false

    /// The states in memory, numbered from one.
    private var memory: [Machine] = []
    /// For each state on disk, in number order after the last state in memory: its byte offset in the spilled
    /// stream, or `-1 - k` for the `k`th state kept whole.
    private var index: [Int] = []
    private var whole: [Machine] = []
    private var disk: Disk

    init() {
        let environment = ProcessInfo.processInfo.environment
        memoryCeiling = environment["SWIFTTLA_QUEUE_MEMORY_MB"].flatMap(Int.init).map { $0 << 20 }
            ?? Int(clamping: ProcessInfo.processInfo.physicalMemory / 2)
        chunkBytes = environment["SWIFTTLA_QUEUE_CHUNK_BYTES"].flatMap(Int.init) ?? 4 << 20
        disk = Disk(directory: URL(fileURLWithPath: environment["SWIFTTLA_QUEUE_DIRECTORY"] ?? NSTemporaryDirectory())
            .appendingPathComponent("swifttla-states-\(ProcessInfo.processInfo.processIdentifier)-\(UInt64.random(in: 0...UInt64.max))"))
    }

    var count: Int { memory.count + index.count }
    var spilledStates: Int { index.count }

    /// True once, the first time the process is found past the ceiling. Reads the resident size only once per
    /// `memoryCheckInterval` calls.
    mutating func passedMemoryCeiling() -> Bool {
        guard !reportedPassing else { return false }
        guard untilMemoryCheck == 0 else {
            untilMemoryCheck -= 1
            return false
        }
        untilMemoryCheck = Self.memoryCheckInterval - 1
        reportedPassing = memoryCeiling == 0 || (Self.residentBytes() ?? 0) > memoryCeiling
        return reportedPassing
    }

    /// Keeps the state numbered `count + 1`.
    mutating func append(_ machine: Machine, onDisk: Bool) throws {
        guard onDisk else {
            precondition(index.isEmpty, "a state in memory after the first on disk would break the numbering")
            return memory.append(machine)
        }
        if let offset = try disk.append(machine, chunkBytes: chunkBytes) {
            index.append(offset)
        } else {
            index.append(-1 - whole.count)
            whole.append(machine)
        }
    }

    /// The state numbered `number`, from one.
    subscript(number: Int) -> Machine {
        mutating get throws {
            if number <= memory.count { return memory[number - 1] }
            let location = index[number - memory.count - 1]
            return location < 0 ? whole[-1 - location] : try disk.read(at: location)
        }
    }

    var statistics: String { disk.statistics(states: index.count - whole.count) }

    func removeFiles() { disk.removeFiles() }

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

    /// The spilled byte stream: full chunks in files, and the chunk being filled in memory. One string table serves
    /// writing and reading, so a state can be read back in any order.
    private struct Disk {
        let directory: URL
        private var coding: (any _QueuedStateCoding)?
        private var writer = _QueuedStateWriter(strings: _QueuedStrings())
        /// Where each written chunk starts in the stream; the tail starts at `written`.
        private var chunkStarts: [Int] = []
        private var written = 0
        private var tail: [UInt8] = []
        /// The chunk read last, which the next read most likely wants again.
        private var cached: (chunk: Int, bytes: [UInt8]) = (-1, [])

        init(directory: URL) { self.directory = directory }

        /// Writes the state and returns its offset, or nil when it has no compact form.
        mutating func append(_ machine: Machine, chunkBytes: Int) throws -> Int? {
            guard let coded = machine as? any _QueuedStateCoding else { return nil }
            if coding == nil { coding = coded }
            let known = writer.strings.count
            do {
                try coded._encodeQueuedState(into: &writer)
            } catch {
                // Nothing will read this write, so the table must not keep its strings either.
                writer.strings.forget(after: known)
                writer.reset()
                return nil
            }
            let offset = written + tail.count
            tail.append(contentsOf: writer.bytes)
            writer.reset()
            if tail.count >= chunkBytes { try writeTail() }
            return offset
        }

        mutating func read(at offset: Int) throws -> Machine {
            guard let coding else { throw _QueuedStateDecodingError.malformed }
            var reader: _QueuedStateReader
            if offset >= written {
                reader = _QueuedStateReader(bytes: tail, position: offset - written, strings: writer.strings)
            } else {
                // The last chunk that starts at or before the offset.
                var low = 0, high = chunkStarts.count - 1
                while low < high {
                    let middle = (low + high + 1) / 2
                    if chunkStarts[middle] <= offset { low = middle } else { high = middle - 1 }
                }
                if cached.chunk != low {
                    cached = (low, [UInt8](try Data(contentsOf: directory.appendingPathComponent("chunk-\(low)"))))
                }
                reader = _QueuedStateReader(bytes: cached.bytes, position: offset - chunkStarts[low], strings: writer.strings)
            }
            return try Self.decode(coding, from: &reader)
        }

        private static func decode(_ coded: some _QueuedStateCoding, from reader: inout _QueuedStateReader) throws -> Machine {
            guard let machine = try coded._decodingQueuedState(from: &reader) as? Machine else {
                throw _QueuedStateDecodingError.malformed
            }
            return machine
        }

        private mutating func writeTail() throws {
            if chunkStarts.isEmpty { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
            try Data(tail).write(to: directory.appendingPathComponent("chunk-\(chunkStarts.count)"))
            chunkStarts.append(written)
            written += tail.count
            tail.removeAll(keepingCapacity: true)
        }

        func statistics(states: Int) -> String {
            let bytes = written + tail.count
            let perState = states == 0 ? 0 : Double(bytes) / Double(states)
            return "states on disk: \(states), \(String(format: "%.1f", perState)) bytes each, \(bytes >> 10) KB in "
                + "\(chunkStarts.count) chunk files"
        }

        func removeFiles() {
            guard !chunkStarts.isEmpty else { return }
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
