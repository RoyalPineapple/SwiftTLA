import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum RecordActionParameterModel {
    struct Packet: Hashable, Sendable {
        let count: Int
        let ready: Bool
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.ready == rhs.ready }
        func hash(into hasher: inout Hasher) { hasher.combine(ready) }
    }

    struct State {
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

@TLAModel
enum BoundedPacketActionModel {
    enum Symbol: String, CaseIterable, FiniteTLAValueDomain {
        case first, second
        static let finiteValues = allCases
        static var defaultValue: Self { .first }
        var tlaValue: TLAValue { .constant(rawValue) }
    }
    struct Packet: Hashable, Sendable {
        let elements: [Symbol]
    }

    struct Configuration {
        @TLADomain(IntRange(1, through: 2)) package let limit: Int
    }

    struct State {
        var size: Int = 0
    }

    enum Action: Hashable, Sendable {
        case write(packet: Packet)
        case reset
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "BoundedPacketActions") { state, config in
            let lengths = IntRange(1, through: config.limit)
            let packets = Sequences(of: Set<Symbol>([.first, .second]), lengths: lengths).mapping { elements in
                Packet.expression(elements: elements)
            }
            Do(Action.Label.write, over: packets) { packet in state.size.set(packet.elements.count) }
            Do(Action.Label.reset) { state.size.set(0) }
        }
    }
}
