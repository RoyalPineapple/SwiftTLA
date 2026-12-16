import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum ImplicitTerminationCounter {
    @_FixtureState struct State { var value: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case advance }

    static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
        Algorithm("counter", fairness: .weak) {
            Do(Action.advance, when: state.value < 5) {
                state.value += 1
                Stop()
            }
        }
    }
}

@TLAModel(.fixture)
enum ExplicitTerminationCounter {
    @_FixtureState struct State { var value: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case advance, Terminating }

    static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
        Algorithm("counter", fairness: .weak) {
            Do(Action.advance, when: state.value < 5) {
                state.value += 1
                Stop()
            }
        }
    }
}
