/// The checker side: an unreduced search, a reduced search, and the soundness test.

/// A total order on states over model values, used only to pick an orbit's representative. It exists for
/// `Key == ModelValue`, in the checker, never in the model.
protocol CheckerOrdered { var formalText: String { get } }

extension KeyedVisit.State: CheckerOrdered where Key == ModelValue {
    var formalText: String { "\(seen.sorted())|\(last)" }
}

extension KeyedReach.State: CheckerOrdered where Key == ModelValue {
    var formalText: String { "\(reached.sorted())" }
}

struct Exploration<Model: GenericModel> where Model.Key == ModelValue, Model.State: CheckerOrdered {
    let configuration: Model.Configuration
    let group: [[ModelValue: ModelValue]]

    func rename(_ state: Model.State, _ permutation: [ModelValue: ModelValue]) -> Model.State {
        state.renamingKeys { permutation[$0] ?? $0 }
    }

    /// The orbit representative TLC would fingerprint: the least renaming under the checker's order.
    func canonical(_ state: Model.State) -> Model.State {
        group.map { rename(state, $0) }.min { $0.formalText < $1.formalText }!
    }

    func reachable(reduced: Bool) -> Set<Model.State> {
        let start = Model.initial(configuration).map { reduced ? canonical($0) : $0 }
        var seen = Set(start), queue = start
        while let state = queue.popLast() {
            for next in Model.successors(of: state, configuration) {
                let stored = reduced ? canonical(next) : next
                if seen.insert(stored).inserted { queue.append(stored) }
            }
        }
        return seen
    }

    /// The soundness test, independent of TLC: every permutation in the group commutes with the step body
    /// on every reachable state, and maps the initial states onto themselves. If this holds, the reduced
    /// graph is the quotient of the full graph; the test also checks that directly by counting orbits.
    func permutationsCommuteWithSteps(on states: Set<Model.State>) -> Bool {
        let initial = Set(Model.initial(configuration))
        return group.allSatisfy { permutation in
            Set(initial.map { rename($0, permutation) }) == initial
                && states.allSatisfy { state in
                    Set(Model.successors(of: state, configuration).map { rename($0, permutation) })
                        == Set(Model.successors(of: rename(state, permutation), configuration))
                }
        }
    }
}
