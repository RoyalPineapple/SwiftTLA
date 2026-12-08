import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ScopedReachabilityClaims {
    package struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([0, 1])])) package let members: Set<Int>
    }

    package struct State {
        package var owner: Int = 0
    }

    package enum Action: Hashable, Sendable {
        case visit(process: Int)
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            let Ownership = Algorithm {
                Each(config.members, scoped: { member, process in
                    let visited = process.localVar(initial: false)
                    Do(Action.Label.visit) {
                        Assign(state.owner, to: member)
                        Assign(visited, to: true)
                        Goto(Action.Label.visit)
                    }
                    let AllOwn = Reachable { state.owner == member }
                    let AllVisited = Reachable { visited }
                    SwiftTLA.Validation("Exclusive") { Bind(config.members, to: Set<Int>([0, 1])) }
                        .expect(AllOwn, .violated)
                    SwiftTLA.Validation("Empty") { Bind(config.members, to: Set<Int>([])) }
                    SwiftTLA.Validation("Selected") { Bind(config.members, to: Set<Int>([0, 1])) }
                        .checking(only: [AllVisited])
                })
                Reachable("EitherOwns") { state.owner == 0 || state.owner == 1 }
            }
            Ownership
            Reachable("Initial") { true }

        }
    }
}
