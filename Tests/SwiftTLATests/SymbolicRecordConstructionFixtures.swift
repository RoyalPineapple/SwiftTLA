import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SymbolicRecordConstructionModel {
    struct Payload: Hashable, Sendable {
        let value: Int
        static func == (lhs: Self, rhs: Self) -> Bool { true }
        func hash(into hasher: inout Hasher) { hasher.combine(0) }
    }
    struct Packet: Hashable, Sendable { let payload: Payload; let ready: Bool }

    struct Configuration {
        @TLADomain(SetExpr<Payload>.literal(
                Payload(value: 0), Payload(value: 1), Payload(value: 2), Payload(value: 3)
            )) package let start: Payload
    }

    struct State {
        var packet: Packet
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SymbolicRecordConstructionModel") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                packet: .value(Packet.expression(
                payload: Payload.expression(value: config.start.expr.value), ready: false)))

            Do(Action.advance, when: state.packet.payload.value < 4) {
                let saved = state.packet
                Assign(state.packet, to: Packet.expression(
                    payload: Payload.expression(value: saved.payload.value + 1), ready: true))
            }
            let configured = SwiftTLA.Validation(label: "Configured") { Bind(config.start, to: Payload(value: 2)) }
            configured
        }
    }
}
