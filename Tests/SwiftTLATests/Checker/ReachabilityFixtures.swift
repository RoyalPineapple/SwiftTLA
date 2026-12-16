import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum ReachabilityCounter {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(IntRange(0, through: 3)) package let target: Int
        @TLADomain(IntRange(1, through: 2)) package let exploredThrough: Int
    }

    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ReachabilityCounter") { state, config in
            Algorithm("counter", label: "Counter") {
                Do(Action.advance, when: state.count < 2) {
                    Assign(state.count, to: state.count + 1)
                    Goto(Action.advance)
                }
                StateConstraint(state.count <= config.exploredThrough)
            }
            Invariant("Bounded") { state.count <= 2 }
            Reachable("Target") { state.count == config.target }
        }
    }
}
