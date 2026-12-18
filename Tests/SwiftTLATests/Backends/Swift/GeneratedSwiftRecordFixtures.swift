import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// A Swift type the model never stores. The model's aliases `Swift` and `Array` name it, so generated code that
/// spells a standard type without its module qualification, or the `Array` initializer, fails to compile.
struct GeneratedSwiftRecordUnusedHelper {
    let value: Int
    init(value: Int) { self.value = value + 1 }
}

@TLAModel
struct GeneratedSwiftRecord {
    struct Packet: Hashable, FormalCollectionElement {
        let count: Int
        let ready: Bool
    }

    typealias Swift = GeneratedSwiftRecordUnusedHelper
    typealias Array = GeneratedSwiftRecordUnusedHelper

    private(set) var packet = Packet(count: 0, ready: false)
    private(set) var previousCount = -1
    private(set) var history: [Packet] = [Packet(count: 0, ready: false)]
    private(set) var archive: FormalSet<Packet> = [Packet(count: 0, ready: false), Packet(count: 1, ready: false)]
    private(set) var lookup: FormalDictionary<Packet, Int> = [Packet(count: 0, ready: false): 0, Packet(count: 1, ready: false): 1]
    // The process's own packet: part of the snapshot, not of the public state, so two successors can share a state.
    @Control private(set) var localPacket: [Int: Packet] = [0: Packet(count: 0, ready: false)]

    @SwiftTLAMacros.Process("generatedSwiftRecord")
    private static func run(@In(Set<Int>([0])) process: Int) async throws {
        try await advance(process)
    }

    @Step private mutating func advance(_ process: Int) throws {
        let saved = packet
        try #when(saved.count == 0)
        let input = try #oneOf(1...2)
        packet = Packet(count: input, ready: true)
        history = [Packet(count: input, ready: true)]
        let hidden = try #oneOf(1...2)
        localPacket[process] = Packet(count: hidden, ready: false)
        archive.insert(Packet(count: 1, ready: false))
        lookup[Packet(count: 0, ready: false)] = lookup[Packet(count: 0, ready: false)]! + 1
        previousCount = saved.count
    }

    @TLAName("RecordCardinality") @Invariant var recordCardinality: Bool {
        Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false), Packet(count: 1, ready: false)]).count == 2
            && Set.all(subsetsOf: archive).count == 4
            && Dictionary.all(from: 0...0, to: archive).count == 2
            && Dictionary.all(from: archive, to: Set([0, 1])).count == 4
            && lookup.keys.count == 2
            && lookup[Packet(count: 1, ready: false)]! == 1
    }

    // Key sets built by mapping compare equal to the dictionary's keys in both operand orders.
    @TLAName("DictionaryKeyIdentity") @Invariant var dictionaryKeyIdentity: Bool {
        Set(lookup.keys) == Set(Set([0, 1]).map { count in Packet(count: count, ready: false) })
            && Set(Set([0, 1]).map { count in Packet(count: count, ready: false) }) == Set(lookup.keys)
            && !(Set(Set([0, 9]).map { count in Packet(count: count, ready: false) }) == Set(lookup.keys))
            && !(Set(lookup.keys) == Set([Packet(count: 0, ready: false)]))
    }

    @TLAName("RecordForAll") @Invariant var recordForAll: Bool {
        !Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)]).allSatisfy { $0.count == 1 }
            && !Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)]).allSatisfy { $0.count == 2 }
            && Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)]).allSatisfy { $0.count > 0 }
    }

    @TLAName("RecordExists") @Invariant var recordExists: Bool {
        Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)]).contains { $0.count == 1 }
            && Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)]).contains { $0.count == 2 }
            && !Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)]).contains { $0.count == 3 }
    }

    @TLAName("RecordMapping") @Invariant var recordMapping: Bool {
        Set(Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)]).map { $0.count }).count == 2
            && Set(Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)]).map { _ in 1 }).count == 1
    }

    @TLAName("RecordSelection") @Invariant var recordSelection: Bool {
        #choose(from: Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)])) { candidate in
            candidate.count == 1
        } == Packet(count: 1, ready: false)
            && #choose(from: Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)])) { $0.count == 2 }
            == Packet(count: 2, ready: false)
    }

    @TLAName("RecordFilterDomain") @Invariant var recordFilterDomain: Bool {
        Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)]).filter { value in value.count > 0 }.count == 2
            && Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)]).filter { value in value.count > 2 }.isEmpty
            && archive.filter { value in value.count > 0 }.count == 1
    }

    @TLAName("RecordMapDomain") @Invariant var recordMapDomain: Bool {
        Set(Set(1...3).map { value in Packet(count: value % 2, ready: false) }).count == 2
            && Set(Set(1...3).map { _ in Packet(count: 1, ready: false) }).count == 1
            && Set(archive.map { value in Packet(count: value.count + 1, ready: false) }).count == 2
    }

    @TLAName("RecordUnionDomain") @Invariant var recordUnionDomain: Bool {
        Set([Packet(count: 1, ready: false)]).union(Set([Packet(count: 2, ready: false)])).count == 2
            && Set([Packet(count: 1, ready: false)]).union(Set([Packet(count: 1, ready: false)])).count == 1
    }

    @TLAName("RecordIntersectionDomain") @Invariant var recordIntersectionDomain: Bool {
        Set([Packet(count: 1, ready: false)]).intersection(Set([Packet(count: 2, ready: false)])).isEmpty
            && Set(Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)])
                .intersection(Set([Packet(count: 2, ready: false)])).map { value in value.count }).count == 1
    }

    @TLAName("RecordDifferenceDomain") @Invariant var recordDifferenceDomain: Bool {
        Set([Packet(count: 1, ready: false)]).subtracting(Set([Packet(count: 2, ready: false)])).count == 1
            && Set([Packet(count: 1, ready: false)]).subtracting(Set([Packet(count: 1, ready: false)])).isEmpty
    }

    @TLAName("RecordFlattenedDomain") @Invariant var recordFlattenedDomain: Bool {
        Set(Set(1...2).flatMap { value in [Packet(count: value, ready: false), Packet(count: value + 1, ready: false)] }).count == 3
            && Set(Set(1...2).flatMap { _ in [Packet(count: 1, ready: false)] }).count == 1
    }

    // The last branch divides by zero; the conditions never select it.
    @TLAName("RecordConditionalDomain") @Invariant var recordConditionalDomain: Bool {
        (packet.count == 0
            ? Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)])
            : packet.count != 0
                ? Set([Packet(count: 3, ready: false), Packet(count: 4, ready: false)])
                : Set([Packet(count: 1 / (packet.count - packet.count), ready: false)])).count == 2
            && (packet.count == 0
                ? Set([Packet(count: 1, ready: false), Packet(count: 1, ready: false)])
                : Set<Packet>()).count == (packet.count == 0 ? 1 : 0)
    }

    // The first true condition selects the value, though the second is true as well.
    @TLAName("OrderedCaseSelection") @Invariant var orderedCaseSelection: Bool {
        (packet.count >= 0 ? 1 : packet.count >= 0 ? 2 : 0) == 1
            && Packet(count: 7, ready: false).count == 7
            && [1, 2].count == 2
            && [0: 1].keys.count == 1
            && history.first!.count == packet.count
            && [0: Packet(count: 7, ready: false)][0]!.count == 7
    }

    @TLAName("Bounded") @Invariant var bounded: Bool {
        packet.count <= 1 && archive.count == 2
            && (packet.ready
                ? packet != Packet(count: 9, ready: true) && [packet] != [Packet(count: 9, ready: true)]
                : !(packet == Packet(count: 9, ready: false)))
    }
}
