import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ScenarioExpectations {
    struct Configuration {
        @TLADomain(IntRange(1, through: 2)) package let limit: Int
    }

    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ScenarioExpectations") { state, config in
            Algorithm("counter", label: "Counter") {
                Do(Action.advance, when: state.value < config.limit) {
                    Assign(state.value, to: state.value + 1)
                    Goto(Action.advance)
                }
            }
            Invariant("Bounded") { state.value <= config.limit }
            let beyondLimit = Reachable("BeyondLimit") { state.value > config.limit }
            SwiftTLA.Validation("expectedUnreachableGoal", label: "Expected unreachable goal") {
                Bind(config.limit, to: 2)
            }.expect(beyondLimit, .violated).expectDeadlock(.violated)
            SwiftTLA.Validation("derivedLimit") {
                Bind(config.limit, to: IntRange(1, through: 2).cardinality)
            }
        }
    }
}
