import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum RecordActionParameterModel {
    struct Packet: Hashable, Sendable {
        let count: Int
        let ready: Bool
    }

    @_FixtureState struct State {
        var packet: Packet
    }

    enum Action: Hashable, Sendable {
        case conflicting
        case matching
        case construct(input: Packet)
        case update(input: Packet)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RecordActionParameterModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                packet: .oneOf(SetExpr<Packet>.literal(Packet(count: 0, ready: false), Packet(count: 0, ready: false)).filtering { value in value.count == 0 }))

            SwiftTLA.Action("conflicting") {
                state.packet.becomes(Packet(count: 1, ready: false))
                state.packet.becomes(Packet(count: 2, ready: false))
            }
            SwiftTLA.Action("matching") {
                state.packet.becomes(Packet(count: 1, ready: false))
                state.packet.becomes(Packet(count: 1, ready: false))
            }
            Do(Action.Label.construct, over: SetExpr<Packet>.literal(Packet(count: 1, ready: false), Packet(count: 2, ready: false), Packet(count: 1, ready: false)).filtering { value in value.count > 0 }.mapping { value in value.expr }) { input in
                Assign(state.packet, to: Packet.expression(count: input.count, ready: false))
            }
            Do(Action.Label.update, over: SetExpr<Packet>.literal(Packet(count: 1, ready: false)).union(SetExpr<Packet>.literal(Packet(count: 2, ready: false)))) { input in
                Assign(state.packet.count, to: input.count)
            }
        }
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
    var size: Int = 0

    var lengths: ClosedRange<Int> { 1...limit }
    var sequences: Set<[Symbol]> { Array.all(of: Symbol.allCases, counts: lengths) }
    var packets: Set<Packet> { Set(sequences.map { elements in Packet(elements: elements) }) }

    @Action("write") mutating func write(@In(\Self.packets) packet: Packet) { size = packet.elements.count }
    @Action("reset") mutating func reset() { size = 0 }
}
