import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum RecurringPopulation {
    package struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([0]), Set<Int>([0, 1]), Set<Int>([2])])) package let members: Set<Int>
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
                    let EachRecurs = AlwaysEventually(state.value == member)
                    Eventually("EachVisits", visited)
                    let EachProgress = Temporal(.conditional(state.value == member,
                        then: .alwaysStep(on: state.value) { before, after in
                            before + after == 1 && member == 0
                        },
                        else: .eventually(state.value == member)))
                    SwiftTLA.Validation("Empty") { Bind(config.members, to: Set<Int>([])) }
                    SwiftTLA.Validation("One") { Bind(config.members, to: Set<Int>([0])) }
                    SwiftTLA.Validation("Two") { Bind(config.members, to: Set<Int>([0, 1])) }
                    SwiftTLA.Validation("outsideCycle", label: "Outside cycle") { Bind(config.members, to: Set<Int>([2])) }
                        .expect(EachRecurs, .violated)
                        .expect(EachProgress, .violated)
                })
            }
            Toggle

        }
    }
}
