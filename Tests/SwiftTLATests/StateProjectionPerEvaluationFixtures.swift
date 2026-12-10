import SwiftTLA
import SwiftTLAMacros

/// Authored `FormalDictionary<Int, Int>` storage differs from the Swift dictionary generated code computes with,
/// so every read of `values` is a projection. Each evaluation reads it several times.
@TLAModel
enum ProjectedStatePerEvaluationModel {
    struct State {
        var values: FormalDictionary<Int, Int> = [1: 0, 2: 1]
        var rounds: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case shift, reset }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.shift) {
                Guard(state.rounds < 3 && state.values[1] <= state.values[2])
                Assign(state.values[1], to: state.values[2] + 1)
                Assign(state.rounds, to: state.rounds + 1)
            }
            Do(Action.reset) {
                Guard(state.values[1] == 2)
                Assign(state.values[1], to: state.values[2] - 1)
                Assign(state.rounds, to: state.rounds)
            }
            Invariant("Bounded") {
                state.values[1] <= state.values[2] + 1 && state.values[2] == 1
            }
            Invariant("SecondFixed") { state.values[2] == 1 }
            ActionConstraint(on: state.values) { before, after in
                after[1] != before[1] && after[2] == before[2] && before[2] == 1
            }
        }
    }
}
