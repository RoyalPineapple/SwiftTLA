// This inductive check starts from any permitted consensus state with at most one chosen value.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Paxos/MCConsensus.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum PaxosInductiveConsensusModel {
    package struct Configuration {
        @TLAName("Value") package let values: Set<FormalString>
    }

    package struct State {
        package var chosen: Set<FormalString>
    }

    package enum Action: String, CaseIterable, Sendable {
        case choose = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCConsensus") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.finiteSets)
            Assume(!config.values.isEmpty)
            let state = State.initially(in: scope,
                chosen: .oneOf(Subsets(of: config.values).filter { subset in subset.count <= 1 }))
            Do(Action.choose) {
                Guard(state.chosen.isEmpty)
                With(config.values) { value in state.chosen.insert(value) }
            }
            Invariant("Inv") {
                state.chosen.isSubset(of: config.values)
                state.chosen.count <= 1
            }
        }
    }
}

package enum PaxosInductiveConsensusChecks {
    package typealias Run = PaxosInductiveConsensusModel.Machine.ValidationScenario

    package static let published = Run.run("published", configuration: .init(values: ["a", "b", "c"]),
                                           checking: [.Inv], deadlock: nil)
    package static let newValues = Run.run("NewValues", configuration: .init(values: ["red", "green", "blue", "orange"]),
                                           checking: [.Inv], deadlock: nil)
}
