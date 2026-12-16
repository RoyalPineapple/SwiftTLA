import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SupersededAssignmentModel {
    @_FixtureState struct State {
        var count: Int = 0
        var note: Int = 0
        var flagged: Bool = false
        var limit: Int
    }

    enum Action: String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                limit: .oneOf(SetExpr<Int>.literal(9_223_372_036_854_775_806, 9_223_372_036_854_775_807)))
            // Independent steps permit repeated writes. A PlusCal label assigns each target only once.
            Do(Action.advance) {
                If(state.count == 0) {
                    Assign(state.count, to: 3)
                    Assign(state.note, to: 7)
                    Assign(state.flagged, to: true)
                    Assign(state.count, to: 4)
                    Assign(state.count, to: state.limit + 1)
                    Assign(state.count, to: 6)
                } else: {
                    Assign(state.note, to: 5)
                }
            }
        }
    }
}
