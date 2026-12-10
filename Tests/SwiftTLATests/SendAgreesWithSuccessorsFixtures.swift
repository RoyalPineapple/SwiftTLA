import SwiftTLA
import SwiftTLAMacros

/// Scans the configured input with a cursor. The loop step writes scalars only, under conditions, and
/// each arm can fail in a different operand: an index outside the input, an overflow in a condition,
/// an overflow in an assignment. `settle` is disabled for a total that is not positive, and its two
/// assignments can both fail.
@TLAModel
enum ConditionalScalarScan {
    struct Configuration {
        @TLADomain(Sequences(of: IntRange(-1, through: 3))) package let input: [Int]
    }

    struct State {
        var cursor: Int
        var total: Int
        var bound: Int
        var parked: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case scan
        case settle
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ConditionalScalarScan") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                cursor: .oneOf(IntRange(0, through: 1)),
                total: .oneOf(SetExpr<Int>.literal(0, 3, 9223372036854775807)),
                bound: .oneOf(IntRange(0, through: 3)))

            let scan = Algorithm(label: "ConditionalScalarScan") {
                While(Action.scan, state.cursor < state.bound) {
                    If(config.input[state.cursor + 1] < 0) {
                        Assign(state.total, to: state.total + state.total)
                        Assign(state.cursor, to: state.cursor + 1)
                    }.ElseIf(state.total + config.input[state.cursor + 1] > 5) {
                        Assign(state.total, to: 0)
                        Assign(state.cursor, to: state.cursor + 1)
                    } else: {
                        Assign(state.total, to: state.total + config.input[state.cursor + 1])
                        Assign(state.cursor, to: state.cursor + 1)
                    }
                }
                Do(Action.settle) {
                    Guard(state.total > 0)
                    Assign(state.total, to: state.total + state.total)
                    Assign(state.parked, to: config.input[state.bound])
                }
            }
            scan
        }
    }
}
