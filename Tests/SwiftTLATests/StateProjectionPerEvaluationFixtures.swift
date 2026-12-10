import SwiftTLA
import SwiftTLAMacros

/// Authored `FormalDictionary` storage differs from the dictionary generated code computes with,
/// so every read of `values` is a projection. Each evaluation reads it several times.
@TLAModel
enum ProjectedStatePerEvaluationModel {
    enum Key: Int, CaseIterable, FormalCollectionElement { case first = 1, second = 2 }

    struct State {
        var values: FormalDictionary<Key, Int> = [.first: 0, .second: 1]
        var rounds: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case shift, reset }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.shift) {
                Guard(state.rounds < 3 && state.values[.first] <= state.values[.second])
                Assign(state.values[.first], to: state.values[.second] + 1)
                Assign(state.rounds, to: state.rounds + 1)
            }
            Do(Action.reset) {
                Guard(state.values[.first] == 2)
                Assign(state.values[.first], to: state.values[.second] - 1)
                Assign(state.rounds, to: state.rounds)
            }
            Invariant("Bounded") {
                state.values[.first] <= state.values[.second] + 1 && state.values[.second] == 1
            }
            Invariant("SecondFixed") { state.values[.second] == 1 }
            ActionConstraint(on: state.values) { before, after in
                after[.first] != before[.first] && after[.second] == before[.second] && before[.second] == 1
            }
        }
    }
}
