import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum ConstrainedReplayCounter {
    @_FixtureState struct State { var value: Int = 0 }

    enum Action: String, CaseIterable, Sendable {
        case probe
        case advance
        case finish
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.probe, when: state.value == 0) { state.value.set(1) }
            Do(Action.advance, when: state.value == 0) { state.value.set(2) }
            Do(Action.finish, when: state.value == 2) {
                Either {
                    When(state.value == 2) { state.value.set(3) }
                    When(state.value == 2) { state.value.set(3) }
                }
            }
            // `probe` leaves zero for one and is excluded; `advance` leaves zero for two and is kept.
            ActionConstraint(on: state.value) { before, after in before > 0 || after == 2 }
            Invariant("Safe") { state.value < 3 }
        }
    }
}
