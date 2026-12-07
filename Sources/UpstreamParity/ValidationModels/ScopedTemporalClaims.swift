import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ScopedTemporalClaims {
    package struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([0, 1])])) package let members: Set<Int>
    }

    package struct State {
        package var value: Int = 0
    }

    package enum Action: Hashable, Sendable {
        case toggle(process: Int)
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            let Toggle = Algorithm {
                Each(config.members, fairness: .weak, scoped: { member, process in
                    let visited = process.localVar(initial: false)
                    While(Action.Label.toggle, true) {
                        Assign(state.value, to: 1 - state.value)
                        Assign(visited, to: true)
                    }
                    AlwaysEventually("Recurs", state.value == member)
                    EventuallyAlways("Settles", visited)
                })
                Always("Bounded", state.value >= 0 && state.value <= 1)
                LeadsTo("Responds", state.value == 0, state.value == 1)
            }
            Toggle
            Eventually("Started", state.value == 1)
            let All = SwiftTLA.Validation { Bind(config.members, to: Set<Int>([0, 1])) }
            All
        }
    }
}
