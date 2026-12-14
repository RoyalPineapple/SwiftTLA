import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ConfiguredProcessMachine {
    package struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1]), Set<Int>([1, 2, 3])])) package let nodes: Set<Int>
    }

    package struct State {
        package var selected: Set<Int>
    }

    package enum Action: Hashable, Sendable {
        case visit(process: Int)
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope,
                selected: .value(Set<Int>([])))

            Algorithm("Visits") {
                Each(config.nodes, scoped: { member, process in
                    let visited = process.localVar(initial: false)
                    Do(Action.Label.visit) {
                        Assign(state.selected, to: state.selected.inserting(member))
                        Assign(visited, to: true)
                    }
                })
            }
            Invariant("Members") { state.selected.isSubset(of: config.nodes) }
            Reachable("Complete") { state.selected == config.nodes }
            let allVisited = Eventually("AllVisited", state.selected == config.nodes)
            SwiftTLA.Validation("Empty") { Bind(config.nodes, to: Set<Int>([])) }
            SwiftTLA.Validation("One") { Bind(config.nodes, to: Set<Int>([1])) }.expect(allVisited, .violated)
            SwiftTLA.Validation("Three") { Bind(config.nodes, to: Set<Int>([1, 2, 3])) }.expect(allVisited, .violated)
        }
    }
}

@TLAModel
package enum WeaklyFairConfiguredProcessMachine {
    package struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1]), Set<Int>([1, 2, 3])])) package let nodes: Set<Int>
    }

    package struct State {
        package var selected: Set<Int>
    }

    package enum Action: Hashable, Sendable {
        case visit(process: Int)
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope,
                selected: .value(Set<Int>([])))

            Algorithm("Visits") {
                Each(config.nodes, fairness: .weak) { member in
                    While(Action.Label.visit, true) {
                        Assign(state.selected, to: state.selected.inserting(member))
                    }
                }
            }
            let allVisited = Eventually("AllVisited", state.selected == config.nodes)
            SwiftTLA.Validation("Empty") { Bind(config.nodes, to: Set<Int>([])) }
            SwiftTLA.Validation("One") { Bind(config.nodes, to: Set<Int>([1])) }
            SwiftTLA.Validation("Three") { Bind(config.nodes, to: Set<Int>([1, 2, 3])) }
            SwiftTLA.Validation("oneWithoutSpecificationFairness", label: "One without specification fairness") {
                Bind(config.nodes, to: Set<Int>([1]))
            }
                .behavior(.initialAndNext).expect(allVisited, .violated)
        }
    }
}

@TLAModel
package enum StronglyFairConfiguredProcessMachine {
    package struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1]), Set<Int>([1, 2, 3])])) package let nodes: Set<Int>
    }

    package struct State {
        package var selected: Set<Int>
    }

    package enum Action: Hashable, Sendable {
        case visit(process: Int)
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope,
                selected: .value(Set<Int>([])))

            Algorithm("Visits") {
                Each(config.nodes, fairness: .strong) { member in
                    While(Action.Label.visit, true) {
                        Assign(state.selected, to: state.selected.inserting(member))
                    }
                }
            }
            let allVisited = Eventually("AllVisited", state.selected == config.nodes)
            SwiftTLA.Validation("Empty") { Bind(config.nodes, to: Set<Int>([])) }
            SwiftTLA.Validation("One") { Bind(config.nodes, to: Set<Int>([1])) }
            SwiftTLA.Validation("Three") { Bind(config.nodes, to: Set<Int>([1, 2, 3])) }
            SwiftTLA.Validation("oneWithoutSpecificationFairness", label: "One without specification fairness") {
                Bind(config.nodes, to: Set<Int>([1]))
            }
                .behavior(.initialAndNext).expect(allVisited, .violated)
        }
    }
}
