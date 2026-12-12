import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum AdditionAssignmentModel {
    struct State {
        var value: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                value: .oneOf(IntRange(0, through: 1)))
            // Independent steps: their writes compose in order. A step of an Algorithm is a PlusCal
            // label, which assigns each variable at most once.
            Do(Action.advance) {
                state.value += 1
                state.value += 9_223_372_036_854_775_807 - 3 + state.value * 2
            }
        }
    }
}
