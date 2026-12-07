import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ConditionalTemporalClaims {
    package struct State {
        package var value: Int
    }

    package enum Action: String, CaseIterable, Sendable {
        case converge
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                value: .oneOf(IntRange(0, through: 1)))

            let Converge = Algorithm(fairness: .weak) {
                Do(Action.converge) {
                    Assign(state.value, to: 2)
                    Goto(Action.converge)
                }
                Temporal("startsHere", .conditional(state.value == 0,
                    then: .all([.eventually(state.value == 0), .eventuallyAlways(state.value == 2),
                        (state.value == 0).leadsTo(state.value == 2)]),
                    else: .conditional(state.value == 1,
                        then: .eventually(state.value == 1), else: .always(false))))
                let missesOtherInitial = Temporal(.conditional(state.value == 0,
                    then: .eventually(state.value == 1), else: .eventually(state.value == 2)))
                Validation("mergedPaths", label: "Merged paths") {}.expect(missesOtherInitial, .violated)
            }
            Converge

        }
    }
}
