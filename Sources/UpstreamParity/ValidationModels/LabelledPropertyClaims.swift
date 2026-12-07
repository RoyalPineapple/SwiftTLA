import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum LabelledPropertyClaims {
    package struct State {
        package var value: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let Loop = Algorithm {
                Do(Action.stay) {
                    Assign(state.value, to: state.value)
                    Goto(Action.stay)
                }
                let safe = Invariant(label: "Safety / progress") { state.value == 1 }
                let reachable = Reachable(label: "Safety / progress") { state.value == 0 }
                let always = Always(label: "Safety / progress", state.value == 0)
                let eventually = Eventually(label: "Safety / progress", state.value == 1)
                AlwaysEventually("recurring", label: "Safety / progress", state.value == 0)
                EventuallyAlways("stable", label: "Safety / progress", state.value == 0)
                LeadsTo("response", label: "Safety / progress", state.value == 0, state.value == 0)
                Validation("All", label: "Shared scenario") {}
                    .expect(safe, .violated)
                    .expect(eventually, .violated)
                Validation("Selected", label: "Shared scenario") {}.checking(only: [reachable, always])
            }
            Loop

        }
    }
}
