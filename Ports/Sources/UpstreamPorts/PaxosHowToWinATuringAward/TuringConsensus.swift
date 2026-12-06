// The consensus specification records the value chosen by the protocol.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/PaxosHowToWinATuringAward/Consensus.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct TuringConsensusModel: Sendable {
    package enum Choice: String, CaseIterable, FiniteTLAValueDomain {
        case a, b, c, v1, v2
        package static var defaultValue: Self { .a }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct State { package var chosen: Set<Choice> = Set<Choice>() }

    package enum Action: String, CaseIterable, Sendable { case choose = "Next" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TuringConsensus") { state, scope in
            Extends(.finiteSets)
            let values = scope.parameter(tlaName: "Value", as: Set<Choice>.self, in: Subsets(of: Choice.all.assuming(Set<Choice>.self)))
            Do(Action.choose, when: state.chosen.isEmpty) {
                With(values) { value in state.chosen.insert(value) }
            }
            Invariant("Inv") {
                state.chosen.isSubset(of: values)
                state.chosen.count <= 1
            }
            Validation("published") {
                Bind(values, to: Set<Choice>([.a, .b, .c]))
            }.checkingDeadlock(false)
            Validation("TwoChoices") {
                Bind(values, to: Set<Choice>([.a, .c]))
            }.checkingDeadlock(false)
        }
    }
}
