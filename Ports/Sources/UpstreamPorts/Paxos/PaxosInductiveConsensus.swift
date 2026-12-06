// This inductive check starts from any permitted consensus state with at most one chosen value.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Paxos/MCConsensus.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum PaxosInductiveConsensusModel {
    package struct State {
        package var chosen: Set<FormalString>
    }

    package enum Action: String, CaseIterable, Sendable {
        case choose = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "MCConsensus") { (scope: SpecificationScope) in
            Extends(.finiteSets)
            let values = scope.parameter(tlaName: "Value", as: Set<FormalString>.self, in: Set<Set<FormalString>>([Set(["a", "b", "c"])]))
            Assume(!values.isEmpty)
            let state = State.initially(in: scope,
                chosen: .oneOf(Subsets(of: values).filter { subset in subset.count <= 1 }))
            Do(Action.choose) {
                Guard(state.chosen.isEmpty)
                With(values) { value in state.chosen.insert(value) }
            }
            Invariant("Inv") {
                state.chosen.isSubset(of: values)
                state.chosen.count <= 1
            }
        }
    }
}

package enum PaxosInductiveConsensusChecks {
    package typealias Run = PaxosInductiveConsensusModel.Machine.ValidationScenario

    package static var published: Run {
        get throws {
            try .run("published",
                     configuration: .init(values: ["a", "b", "c"]),
                     checking: [.Inv],
                     deadlock: nil)
        }
    }
}
