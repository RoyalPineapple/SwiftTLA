import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum QualifiedPropertyClaims {
    @_FixtureState struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "QualifiedPropertyClaims") { state in
            Algorithm("loop", label: "Loop") {
                Do(Action.stay) {
                    Assign(state.value, to: state.value)
                    Goto(Action.stay)
                }
                Invariant("safe") { state.value == 0 }
                Reachable("reachable") { state.value == 0 }
                Always("always", state.value == 0)
                Eventually("eventually", state.value == 0)
                AlwaysEventually("recurring", state.value == 0)
                EventuallyAlways("stable", state.value == 0)
                LeadsTo("response", state.value == 0, state.value == 0)
            }
            Validation("all", label: "All") {}
        }
    }
}
