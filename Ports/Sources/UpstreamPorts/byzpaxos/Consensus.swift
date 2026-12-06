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
package struct ConsensusModel: Sendable {
    package enum Choice: String, CaseIterable, FiniteTLAValueDomain {
        case one = "v1"
        case two = "v2"
        case three = "v3"

        package static var defaultValue: Self { .one }
        package static let finiteValues = allCases

        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct State { package var chosen: Set<Choice> = Set<Choice>() }

    package enum Action: String, CaseIterable, Sendable {
        // TLC exposes the translated single loop body as Next.
        case choose = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Consensus") { state, configuration in
            Extends(.finiteSets)
            Extends(.integers)
            let values = configuration.parameter(tlaName: "Value", as: Set<Choice>.self, in: Subsets(of: Choice.all.assuming(Set<Choice>.self)))
            Algorithm("Consensus", fairness: .weak) {

                let choose = Macro {
                    When(state.chosen.isEmpty)
                    With(values) { value in
                        state.chosen.insert(value)
                    }
                }

                Loop(Action.choose) {
                    choose()
                }

                let wellTyped = state.chosen.isSubset(of: values)
                Invariant("TypeOK") { wellTyped }
                Invariant("Inv") {
                    wellTyped
                    state.chosen.count <= 1
                }
                Eventually("Success", !state.chosen.isEmpty)
            }
            Validation("published", label: "Consensus") {
                Bind(values, to: Set<Choice>([.one, .two, .three]))
            }.checkingDeadlock(false)
            Validation("TwoChoices") {
                Bind(values, to: Set<Choice>([.one, .three]))
            }.checkingDeadlock(false)
        }
    }
}
