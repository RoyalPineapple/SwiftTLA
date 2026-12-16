import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// `increment` is always enabled. `claim` is enabled once.
@TLAModel(.fixture)
enum ConcurrentSendCounter {
    @_FixtureState struct State {
        var count: Int = 0
        var claims: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case increment, claim }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.increment) { state.count.set(state.count + 1) }
            Do(Action.claim, when: state.claims == 0) { state.claims.set(1) }
        }
    }
}
