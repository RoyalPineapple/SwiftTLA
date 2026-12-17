import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// One property has a label. Its neighbor has none.
@TLAModel(.fixture)
enum LabelledProperty {
    @_FixtureState struct State {
        var visits: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case visit
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.visit, when: state.visits < 2) {
                state.visits.set(state.visits + 1)
            }
            Invariant("WithinLimit", label: "Within the limit") { state.visits <= 2 }
            Invariant("Nonnegative") { state.visits >= 0 }
        }
    }
}
