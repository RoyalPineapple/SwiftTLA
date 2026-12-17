import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// One start divides by zero and its sibling is valid. The VIEW hides `step`.
@TLAModel(.fixture)
enum ViewedPartialStart {
    @_FixtureState struct State {
        var divisor: Int
        var quotient: Int
        var step: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                divisor: .oneOf(SetExpr<Int>.literal(0, 1)),
                quotient: .value(1 / State.initial(\.divisor)),
                step: .value(0))
            Do(Action.advance, when: state.step < 2) {
                state.step.set(state.step + 1)
            }
            Validation("merged") { }.viewing(state.divisor)
        }
    }
}
