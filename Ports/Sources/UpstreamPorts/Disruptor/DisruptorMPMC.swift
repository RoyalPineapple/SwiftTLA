// Multiple producers claim positions and write into a circular buffer while several readers track their own positions.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Disruptor/Disruptor_MPMC.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DisruptorMPMCModel {
    package enum ThreadID: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case w1, w2, r1, r2, r3
        package static let finiteValues = allCases
        package static var defaultValue: Self { .w1 }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum Empty: String, CaseIterable, FiniteTLAValueDomain {
        case null = "NULL"
        package static let finiteValues = allCases
        package static var defaultValue: Self { .null }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package typealias Slot = OneOf<Int, Empty>
    package struct Buffer: Hashable, Sendable {
        package let slots: [Int: Slot]
        package let readers: [Int: FormalSet<ThreadID>]
        package let writers: [Int: FormalSet<ThreadID>]
    }
    package struct ReadPosition: Hashable, Sendable {
        package let reader: ThreadID
        package let sequence: Int
    }
    package struct Configuration {
        @TLAName("Writers") package let writers: FormalSet<ThreadID>
        @TLAName("Readers") package let readers: FormalSet<ThreadID>
        @TLAName("Size") package let bufferSize: Int
        @TLAName("MaxPublished") package let maxPublished: Int
        @TLAName("NULL_1") package let emptySlot: Empty
    }

    package enum Phase: String, CaseIterable, FormalCollectionElement {
        case advance = "Advance", access = "Access"
    }

    package struct State {
        @TLAName("ringbuffer") package var buffer: Buffer
        @TLAName("next_sequence") package var nextSequence: Int = 0
        @TLAName("claimed_sequence") package var claimedSequence: FormalDictionary<ThreadID, Int>
        package var published: [Int: Bool]
        @TLAName("read") package var readPosition: FormalDictionary<ThreadID, Int>
        package var consumed: FormalDictionary<ThreadID, [Int]>
        @TLAName("pc") package var phase: FormalDictionary<ThreadID, Phase>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("BeginWrite") case beginWrite(writer: ThreadID)
        @TLAName("EndWrite") case endWrite(writer: ThreadID)
        @TLAName("BeginRead") case beginRead(reader: ThreadID)
        @TLAName("EndRead") case endRead(reader: ThreadID)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCDisruptor_MPMC") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .sequences, .finiteSets)
            let writers = config.writers
            let readers = config.readers
            let bufferSize = config.bufferSize
            let maxPublished = config.maxPublished
            let emptySlot = config.emptySlot
            Assume(!writers.isEmpty && !readers.isEmpty && writers.intersection(readers).isEmpty)
            Assume(bufferSize > 0 && maxPublished > 0)
            let threads = writers.union(readers)
            let indices = IntRange(0, through: bufferSize - 1)
            let emptyAccess = Dictionary<Int, FormalSet<ThreadID>>.mapping(over: indices) { _ in FormalSet<ThreadID>() }
            let state = State.initially(in: scope,
                buffer: .value(Buffer.expression(
                    slots: Dictionary<Int, Slot>.mapping(over: indices) { _ in Slot.second(emptySlot) },
                    readers: emptyAccess, writers: emptyAccess)),
                claimedSequence: .value(FormalDictionary<ThreadID, Int>.mapping(over: writers) { _ in -1 }),
                published: .value(Dictionary<Int, Bool>.mapping(over: indices) { _ in false }),
                readPosition: .value(FormalDictionary<ThreadID, Int>.mapping(over: readers) { _ in -1 }),
                consumed: .value(FormalDictionary<ThreadID, [Int]>.mapping(over: readers) { _ in [Int]() }),
                phase: .value(FormalDictionary<ThreadID, Phase>.mapping(over: threads) { _ in Phase.advance }))

            // Each lap reuses the slot and reverses the bit that means published.
            FormalDefinition("IsPublished", taking: Int.self) { sequence -> Expr<Bool> in
                state.published[sequence.modulo(bufferSize)] == (sequence.integerDivided(by: bufferSize).modulo(2) == 0)
            }

            Do(Action.Label.beginWrite, over: writers) { writer in
                let sequence = state.nextSequence
                let slotIndex = sequence.modulo(bufferSize)
                Guard(readers.allSatisfy { reader in state.readPosition[reader] >= sequence - bufferSize })
                Guard(state.phase[writer] == Phase.advance)
                state.claimedSequence[writer].set(sequence)
                state.phase[writer].set(Phase.access)
                state.buffer.writers[slotIndex].insert(writer)
                state.buffer.slots[slotIndex].set(Slot.first(sequence))
                state.nextSequence.set(sequence + 1)
            }
            Do(Action.Label.endWrite, over: writers) { writer in
                let sequence = state.claimedSequence[writer]
                let slotIndex = sequence.modulo(bufferSize)
                Guard(state.phase[writer] == Phase.access)
                state.phase[writer].set(Phase.advance)
                state.buffer.writers[slotIndex].remove(writer)
                state.published[slotIndex].set(!state.published[slotIndex])
            }
            let beginRead = Do(Action.Label.beginRead, over: readers) { reader in
                let sequence = state.readPosition[reader] + 1
                let slotIndex = sequence.modulo(bufferSize)
                Guard(state.phase[reader] == Phase.advance && FormalCall(as: Bool.self, "IsPublished", sequence))
                state.phase[reader].set(Phase.access)
                state.buffer.readers[slotIndex].insert(reader)
                state.consumed[reader].append(state.buffer.slots[slotIndex].assuming(Int.self))
            }
            let endRead = Do(Action.Label.endRead, over: readers) { reader in
                let sequence = state.readPosition[reader] + 1
                let slotIndex = sequence.modulo(bufferSize)
                Guard(state.phase[reader] == Phase.access)
                state.phase[reader].set(Phase.advance)
                state.buffer.readers[slotIndex].remove(reader)
                state.readPosition[reader].set(sequence)
            }
            WeakFairness(each: beginRead)
            WeakFairness(each: endRead)
            Constraint(state.nextSequence <= maxPublished)
            Invariant("NoDataRaces") {
                indices.allSatisfy { i in
                    (state.buffer.readers[i].isEmpty || state.buffer.writers[i].isEmpty) && state.buffer.writers[i].count <= 1
                }
            }
            Invariant("TypeOk") {
                state.buffer.slots.keys == indices && state.buffer.readers.keys == indices && state.buffer.writers.keys == indices
                indices.allSatisfy { i in
                    (state.buffer.slots[i] == Slot.second(emptySlot) || Int.all.contains(state.buffer.slots[i].assuming(Int.self))) &&
                    state.buffer.readers[i].isSubset(of: readers) && state.buffer.writers[i].isSubset(of: writers)
                }
                state.nextSequence >= 0 && Functions(from: writers, to: Int.all).contains(state.claimedSequence)
                Functions(from: indices, to: Bool.all).contains(state.published)
                Functions(from: readers, to: Int.all).contains(state.readPosition)
                Functions(from: threads, to: Set<Phase>([.advance, .access])).contains(state.phase)
                state.consumed.keys == readers && readers.allSatisfy { reader in
                    state.consumed[reader].allSatisfy { sequence in sequence >= 0 }
                }
            }
            let subjects = readers.flatMapping { r in IntRange(0, through: maxPublished - 1).mapping { i in
                ReadPosition.expression(reader: r, sequence: i)
            } }
            let claimedSequences = writers.mapping { writer in state.claimedSequence[writer] }
            let minimumClaim = Select(from: claimedSequences) { sequence in
                writers.allSatisfy { writer in sequence <= state.claimedSequence[writer] }
            }
            let availableSequence = Select(from: claimedSequences.inserting(minimumClaim - 1)) { candidate in
                !FormalCall(as: Bool.self, "IsPublished", candidate) || !writers.contains { writer in
                    state.claimedSequence[writer] == candidate + 1
                        && FormalCall(as: Bool.self, "IsPublished", state.claimedSequence[writer])
                }
            }
            Temporal("Liveliness", forEach: subjects) { pair in
                .eventuallyAlways(pair.sequence > availableSequence || (state.consumed[pair.reader].count >= pair.sequence + 1 &&
                    state.consumed[pair.reader][pair.sequence + 1] == pair.sequence))
            }
        }
    }
}

package enum DisruptorMPMCChecks {
    package typealias Run = DisruptorMPMCModel.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        configuration: .init(writers: [.w1, .w2], readers: [.r1, .r2, .r3], bufferSize: 4, maxPublished: 10, emptySlot: .null),
        checking: [.NoDataRaces, .TypeOk],
        deadlock: nil)

    package static let livelinessCheck = Run.run("LivelinessCheck",
        configuration: .init(writers: [.w1, .w2], readers: [.r1, .r2], bufferSize: 4, maxPublished: 10, emptySlot: .null),
        checking: [.NoDataRaces, .TypeOk, .Liveliness],
        deadlock: nil)

    package static let smallSafety = Run.run("SmallSafety",
        configuration: .init(writers: [.r1], readers: [.w1], bufferSize: 2, maxPublished: 3, emptySlot: .null),
        checking: [.NoDataRaces, .TypeOk], deadlock: nil)

    package static let smallLiveness = Run.run("SmallLiveness",
        configuration: .init(writers: [.r1], readers: [.w1], bufferSize: 2, maxPublished: 3, emptySlot: .null),
        checking: [.NoDataRaces, .TypeOk, .Liveliness], deadlock: nil)
}
