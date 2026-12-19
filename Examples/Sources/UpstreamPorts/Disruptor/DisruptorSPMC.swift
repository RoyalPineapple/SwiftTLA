// One producer writes into a circular buffer while several readers track their own positions.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Disruptor/Disruptor_SPMC.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("MCDisruptor_SPMC") @TLAModel
package struct DisruptorSPMCModel {
    package enum ThreadID: CaseIterable {
        case w, r1, r2, r3
    }
    package enum Empty: CaseIterable {
        @TLAName("NULL") case null
    }
    /// A buffer slot: empty (upstream NULL) until a writer stores a sequence number in it.
    package enum Slot: Hashable, Sendable {
        case empty
        case written(sequence: Int)
    }
    package struct Buffer: Hashable, Sendable {
        package var slots: TotalMap<Int, Slot>
        package var readers: TotalMap<Int, Set<ThreadID>>
        package var writers: TotalMap<Int, Set<ThreadID>>
    }
    package struct ReadPosition: Hashable, Sendable {
        package let reader: ThreadID
        package let sequence: Int
    }
    package enum Phase: String, CaseIterable {
        case advance = "Advance", access = "Access"
    }

    @TLAName("Writers") package let writers: Set<ThreadID>
    @TLAName("Readers") package let readers: Set<ThreadID>
    @TLAName("Size") package let bufferSize: Int
    @TLAName("MaxPublished") package let maxPublished: Int
    @TLAName("NULL_1") package let emptySlot: Empty

    @TLAName("ringbuffer") private(set) package var buffer: Buffer
    private(set) package var published: Int = -1
    @TLAName("read") private(set) package var readPosition: TotalMap<ThreadID, Int>
    private(set) package var consumed: TotalMap<ThreadID, [Int]>
    @TLAName("pc") private(set) package var phase: TotalMap<ThreadID, Phase>

    var indices: Range<Int> { 0..<bufferSize }
    var threads: Set<ThreadID> { writers.union(readers) }
    var subjects: Set<ReadPosition> {
        Set(readers.flatMap { reader in
            (0..<maxPublished).map { sequence in ReadPosition(reader: reader, sequence: sequence) }
        })
    }

    init(writers: Set<ThreadID>, readers: Set<ThreadID>, bufferSize: Int, maxPublished: Int, emptySlot: Empty) {
        self.writers = writers
        self.readers = readers
        self.bufferSize = bufferSize
        self.maxPublished = maxPublished
        self.emptySlot = emptySlot
        buffer = Buffer(
            slots: TotalMap(keys: 0..<bufferSize, repeating: Slot.empty),
            readers: TotalMap(keys: 0..<bufferSize, repeating: Set<ThreadID>()),
            writers: TotalMap(keys: 0..<bufferSize, repeating: Set<ThreadID>()))
        readPosition = TotalMap(keys: readers, repeating: -1)
        consumed = TotalMap(keys: readers, repeating: [Int]())
        phase = TotalMap(keys: writers.union(readers), repeating: Phase.advance)
    }

    @Assumption var validThreads: Bool {
        writers.count == 1 && !readers.isEmpty && writers.intersection(readers).isEmpty
    }

    @Assumption var positiveBounds: Bool { bufferSize > 0 && maxPublished > 0 }

    @TLAName("BeginWrite") @Action mutating func beginWrite(@In(\Self.writers) writer: ThreadID) throws {
        let sequence = published + 1
        let slotIndex = sequence % bufferSize
        try #when(readers.allSatisfy { reader in readPosition[reader] >= sequence - bufferSize })
        try #when(phase[writer] == .advance)
        phase[writer] = .access
        buffer.writers[slotIndex].insert(writer)
        buffer.slots[slotIndex] = .written(sequence: sequence)
    }

    @TLAName("EndWrite") @Action mutating func endWrite(@In(\Self.writers) writer: ThreadID) throws {
        let sequence = published + 1
        let slotIndex = sequence % bufferSize
        try #when(phase[writer] == .access)
        phase[writer] = .advance
        buffer.writers[slotIndex].remove(writer)
        published = sequence
    }

    @Fair(.each) @TLAName("BeginRead") @Action mutating func beginRead(@In(\Self.readers) reader: ThreadID) throws {
        let sequence = readPosition[reader] + 1
        let slotIndex = sequence % bufferSize
        try #when(phase[reader] == .advance && published >= sequence)
        phase[reader] = .access
        buffer.readers[slotIndex].insert(reader)
        // The published guard means a writer has filled the slot, so it is never empty here.
        switch buffer.slots[slotIndex] {
        case .written(let value): consumed[reader].append(value)
        default: break
        }
    }

    @Fair(.each) @TLAName("EndRead") @Action mutating func endRead(@In(\Self.readers) reader: ThreadID) throws {
        let sequence = readPosition[reader] + 1
        let slotIndex = sequence % bufferSize
        try #when(phase[reader] == .access)
        phase[reader] = .advance
        buffer.readers[slotIndex].remove(reader)
        readPosition[reader] = sequence
    }

    @Constraint var stateConstraint: Bool { published < maxPublished }

    @TLAName("NoDataRaces") @Invariant var noDataRaces: Bool {
        indices.allSatisfy { index in
            (buffer.readers[index].isEmpty || buffer.writers[index].isEmpty) && buffer.writers[index].count <= 1
        }
    }

    @TLAName("TypeOk") @Invariant var typeOK: Bool {
        Set(buffer.slots.keys) == Set(indices) && Set(buffer.readers.keys) == Set(indices) && Set(buffer.writers.keys) == Set(indices)
            && indices.allSatisfy { index in
                buffer.readers[index].isSubset(of: readers) && buffer.writers[index].isSubset(of: writers)
            }
            && Set(readPosition.keys) == readers && Set(phase.keys) == threads && Set(consumed.keys) == readers
            && readers.allSatisfy { reader in consumed[reader].allSatisfy { sequence in sequence >= 0 } }
    }

    @TLAName("Liveliness") @Temporal func liveliness(@In(\Self.subjects) position: ReadPosition) -> TemporalProperty {
        .eventuallyAlways(position.sequence > published || (consumed[position.reader].count >= position.sequence + 1
            && consumed[position.reader][position.sequence] == position.sequence))
    }
}

package enum DisruptorSPMCChecks {
    package typealias Run = DisruptorSPMCModel.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        configuration: .init(writers: [.w], readers: [.r1, .r2, .r3], bufferSize: 4, maxPublished: 10, emptySlot: .null),
        checking: [.NoDataRaces, .TypeOk, .Liveliness],
        deadlock: nil)

    package static let small = Run.run("Small",
        configuration: .init(writers: [.r1], readers: [.w], bufferSize: 2, maxPublished: 3, emptySlot: .null),
        checking: [.NoDataRaces, .TypeOk, .Liveliness], deadlock: nil)
}
