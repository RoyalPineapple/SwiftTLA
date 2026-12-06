// The consensus specification records the value chosen by the protocol.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/PaxosHowToWinATuringAward/Consensus.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum TuringConsensusModel {
    package enum Choice: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case a, b, c, v1, v2
        package static var defaultValue: Self { .a }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct State {
        package var chosen: FormalSet<Choice> = []
    }

    package enum Action: String, CaseIterable, Sendable { case choose = "Next" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TuringConsensus") { state, scope in
            Extends(.finiteSets)
            let Value = scope.parameter(as: Set<Choice>.self, in: Subsets(of: Choice.all.assuming(Set<Choice>.self)))
            Do(Action.choose, when: state.chosen.isEmpty) {
                With(Value) { value in state.chosen.insert(value) }
            }
            Invariant("Inv") {
                state.chosen.isSubset(of: Value)
                state.chosen.count <= 1
            }
        }
    }
}

package enum TuringConsensusChecks {
    package typealias Run = TuringConsensusModel.Machine.ValidationScenario

    package static var published: Run {
        get throws {
            try .run("published",
                     configuration: .init(Value: [.a, .b, .c]),
                     checking: [.Inv],
                     deadlock: nil)
        }
    }

    package static var twoChoices: Run {
        get throws {
            try .run("TwoChoices",
                     configuration: .init(Value: [.a, .c]),
                     checking: [.Inv],
                     deadlock: nil)
        }
    }

    package static var scenarios: [Run] { get throws { try [published, twoChoices] } }
}
