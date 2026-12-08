import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ActionReferencesModel {
    package struct State {
        package var count: Int = 0
    }

    package enum Action: Hashable, Sendable {
        case Advance(amount: Int)
        case Stay
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ActionReferences") { state in
            let amount = ActionParameter("amount", values: [1, 2])
            let advance = SwiftTLA.Action("Advance", parameters: [amount]) {
                state.count.becomes(amount).when(state.count == 0)
            }
            advance
            SwiftTLA.Action("Stay") { state.count.becomes(state.count).when(state.count > 0) }
            Invariant("CanAdvance") {
                StateExpr.enabled(advance) || (state.count > 0).stateExpr
            }
            Invariant("InRange") { state.count >= 0 && state.count <= 2 }
            Eventually("EventuallyAdvanced", state.count > 0)
            WeakFairness(advance)
            let ActionReferences = Validation {}
            ActionReferences
        }
    }
}
