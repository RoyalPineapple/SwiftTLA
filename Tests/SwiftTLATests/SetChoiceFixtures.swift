import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SetChoiceMachine {
    struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1]), Set<Int>([1, 2])])) package let members: Set<Int>
    }

    struct State {
        var selected: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SetChoiceMachine") { state, config in
            Do(Action.pick) {
                With(config.members) { member in
                    Assign(state.selected, to: member)
                }
            }
            SwiftTLA.Validation("empty", label: "Empty") {
                Bind(config.members, to: [])
            }
                .expectDeadlock(.violated)
            SwiftTLA.Validation("singleton", label: "Singleton") {
                Bind(config.members, to: [1])
            }
            SwiftTLA.Validation("multiple", label: "Multiple") {
                Bind(config.members, to: [1, 2])
            }
        }
    }
}
