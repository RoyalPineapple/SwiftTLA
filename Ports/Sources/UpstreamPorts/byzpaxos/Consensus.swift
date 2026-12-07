// A single step chooses one proposed value and later steps cannot choose a different one.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/byzpaxos/Consensus.tla

import SwiftTLA
import SwiftTLAMacros

/// The three-value PlusCal consensus model from the Byzantine Paxos example.
///
/// The model states the core safety boundary: one nondeterministically
/// selected value may be chosen, and every execution preserves that choice.
/// The source uses a parameterless `Choose()` macro, a guarded `when`, and a
/// scoped `with`.
@TLAModel
package enum ConsensusModel {
    package enum Choice: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case one = "v1"
        case two = "v2"
        case three = "v3"

        package static var defaultValue: Self { .one }
        package static let finiteValues = allCases

        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct State {
        package var chosen: FormalSet<Choice> = []
    }

    package enum Action: String, CaseIterable, Sendable {
        // TLC exposes the translated single loop body as Next.
        case choose = "Next"
    }

    package struct Configuration {
        @TLAName("Value") package let choices: FormalSet<Choice>
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Consensus") { state, config in
            Extends(.finiteSets)
            Extends(.integers)
            Algorithm("Consensus", fairness: .weak) {

                let choose = Macro {
                    Guard(state.chosen.isEmpty)
                    With(config.choices) { value in
                state.chosen.insert(value)
                    }
                }

                Loop(Action.choose) {
                    choose()
                }

                let wellTyped = state.chosen.isSubset(of: config.choices)
                Invariant("TypeOK") { wellTyped }
                Invariant("Inv") {
                    wellTyped
                    state.chosen.count <= 1
                }
                Eventually("Success", !state.chosen.isEmpty)
            }
        }
    }
}

package enum ConsensusChecks {
    package typealias Run = ConsensusModel.Machine.ValidationScenario

    package static var published: Run {
        .run("published",
             label: "Consensus",
             configuration: .init(choices: [.one, .two, .three]),
             checking: [.TypeOK, .Inv, .Success],
             deadlock: nil)
    }

    package static var twoChoices: Run {
        .run("TwoChoices",
             configuration: .init(choices: [.one, .three]),
             checking: [.TypeOK, .Inv, .Success],
             deadlock: nil)
    }

    package static var scenarios: [Run] { [published, twoChoices] }
}
