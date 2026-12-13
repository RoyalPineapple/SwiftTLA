// The consensus specification records the value chosen by the protocol.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/PaxosHowToWinATuringAward/Consensus.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum TuringConsensusModel {
    package enum Choice: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case a, b, c, v1, v2
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct State {
        package var chosen: FormalSet<Choice> = []
    }

    package enum Action: String, CaseIterable, Sendable { case choose = "Next" }

    package struct Configuration {
        @TLAName("Value") package let choices: FormalSet<Choice>
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "TuringConsensus") { state, config in
            Extends(.finiteSets)
            Do(Action.choose, when: state.chosen.isEmpty) {
                With(config.choices) { value in state.chosen.insert(value) }
            }
            Invariant("Inv") {
                state.chosen.isSubset(of: config.choices)
                state.chosen.count <= 1
            }
        }
    }
}

package enum TuringConsensusChecks {
    package typealias Run = TuringConsensusModel.Machine.ValidationScenario

    package static var published: Run {
        .run("published",
             configuration: .init(choices: [.a, .b, .c]),
             checking: [.Inv],
             deadlock: nil)
    }

    package static var twoChoices: Run {
        .run("TwoChoices",
             configuration: .init(choices: [.a, .c]),
             checking: [.Inv],
             deadlock: nil)
    }

    package static var scenarios: [Run] { [published, twoChoices] }
}
