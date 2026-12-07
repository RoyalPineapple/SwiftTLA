import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ScopedInvariantMachine {
    struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([1, 2])])) package let nodes: Set<Int>
    }

    struct State {
        var value: Int = 0
    }

    enum Action: Hashable, Sendable {
        case visit(process: Int)
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ScopedInvariantMachine") { state, config in
            let top = Invariant { true }
            let visits = Algorithm(label: "Visits") {

                let stable = Invariant { state.value == 0 }
                Each(config.nodes, scoped: { member, process in
                    let visited = process.localVar(_name: "visited", initial: false)
                    Do(Action.Label.visit) {
                        Assign(visited, to: true)
                        Goto(Action.Label.visit)
                    }
                    let unvisited = Invariant { visited == false }
                    SwiftTLA.Validation("all", label: "All") {
                        Bind(config.nodes, to: [1, 2])
                    }.expect(unvisited, .violated)
                })
                stable
                SwiftTLA.Validation("selected", label: "Selected") {
                    Bind(config.nodes, to: [1, 2])
                }.checking(only: [stable, top])
            }
            visits
            top

        }
    }
}
