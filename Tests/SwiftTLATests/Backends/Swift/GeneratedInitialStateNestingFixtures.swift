import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// Sixteen variables: thirteen with one initial value each and three chosen from a set, the last
/// one from a set that depends on the first. Each kind used to add a level of nesting to the
/// generated initial-state code.
@TLAModel(.fixture)
enum ManyVariableInitialStateModel {
    @_FixtureState struct State {
        var c0: Int
        var v0: Int = 0
        var v1: Int = 0
        var v2: Int = 0
        var v3: Int = 0
        var v4: Int = 0
        var v5: Int = 0
        var c1: Int
        var v6: Int = 0
        var v7: Int = 0
        var v8: Int = 0
        var v9: Int = 0
        var v10: Int = 0
        var v11: Int = 0
        var c2: Int
        var v12: Int = 0
    }
    enum Action: String, CaseIterable, Sendable { case advance, Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ManyVariableInitialState") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                c0: .oneOf(IntRange(0, through: 1)),
                c1: .oneOf(IntRange(0, through: 1)),
                c2: .oneOf(IntRange(State.initial(\.c0), through: 1)))
            Algorithm("manyVariableInitialState", label: "ManyVariableInitialState") {
                Do(Action.advance, when: state.v0 < 1) { state.v0 += 1 }
            }
        }
    }
}
