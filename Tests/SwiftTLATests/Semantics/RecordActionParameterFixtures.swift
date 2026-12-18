import SwiftTLA
import SwiftTLAMacros

/// Record-valued action arguments. `construct` builds a new packet from its argument, `update` changes one field of
/// the packet. `conflicting` asks for two different packets in one step, so it never steps; `matching` asks for the
/// same packet twice and steps to it.
@TLAModel
struct RecordActionParameterModel {
    struct Packet: Hashable, Sendable {
        let count: Int
        let ready: Bool
    }

    private(set) var packet: Packet = Packet(count: 0, ready: false)

    var inputs: Set<Packet> { Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)]) }

    @Action("conflicting") mutating func conflicting() throws {
        let first = Packet(count: 1, ready: false)
        let second = Packet(count: 2, ready: false)
        try require(first == second)
        packet = first
    }

    @Action("matching") mutating func matching() throws {
        let first = Packet(count: 1, ready: false)
        let second = Packet(count: 1, ready: false)
        try require(first == second)
        packet = first
    }

    @Action("construct") mutating func construct(@In(\Self.inputs) input: Packet) {
        packet = Packet(count: input.count, ready: false)
    }

    @Action("update") mutating func update(@In(\Self.inputs) input: Packet) {
        packet = Packet(count: input.count, ready: packet.ready)
    }
}

@TLAModel(named: "BoundedPacketActions")
struct BoundedPacketActionModel {
    enum Symbol: CaseIterable {
        case first, second
    }

    struct Packet: Hashable, Sendable {
        let elements: [Symbol]
    }

    @TLADomain(IntRange(1, through: 2)) package let limit: Int
    private(set) var size: Int = 0

    var lengths: ClosedRange<Int> { 1...limit }
    var sequences: Set<[Symbol]> { Array.all(of: Symbol.allCases, counts: lengths) }
    var packets: Set<Packet> { Set(sequences.map { elements in Packet(elements: elements) }) }

    @Action("write") mutating func write(@In(\Self.packets) packet: Packet) { size = packet.elements.count }
    @Action("reset") mutating func reset() { size = 0 }
}
