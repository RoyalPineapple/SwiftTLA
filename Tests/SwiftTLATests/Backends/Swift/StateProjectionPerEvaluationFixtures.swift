import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// Authored `[String: Int]` storage keys its values by Swift strings, which compare canonically equivalent
/// spellings as equal; generated code computes with formal strings. Every read of `values` is a projection,
/// and each evaluation reads it several times.
@TLAModel(.fixture)
enum ProjectedStatePerEvaluationModel {
    @_FixtureState struct State {
        var values: [String: Int] = ["a": 0, "b": 1]
        var rounds: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case shift, reset }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.shift) {
                Guard(state.rounds < 3 && state.values["a"] <= state.values["b"])
                Assign(state.values["a"], to: state.values["b"] + 1)
                Assign(state.rounds, to: state.rounds + 1)
            }
            Do(Action.reset) {
                Guard(state.values["a"] == 2)
                Assign(state.values["a"], to: state.values["b"] - 1)
                Assign(state.rounds, to: state.rounds)
            }
            Invariant("Bounded") {
                state.values["a"] <= state.values["b"] + 1 && state.values["b"] == 1
            }
            Invariant("SecondFixed") { state.values["b"] == 1 }
            ActionConstraint(on: state.values) { before, after in
                after["a"] != before["a"] && after["b"] == before["b"] && before["b"] == 1
            }
        }
    }
}
