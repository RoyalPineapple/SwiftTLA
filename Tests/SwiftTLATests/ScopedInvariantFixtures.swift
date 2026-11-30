import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScopedInvariantMachine {
    enum Step: String, CaseIterable { case visit }

    static var spec: TLASpec {
        #spec("ScopedInvariantMachine") { scope in
            let nodes = scope.parameter(as: Set<Int>.self, in: Set<Set<Int>>([Set<Int>([1, 2])]))

            let top = Invariant { true }
            let visits = Algorithm(label: "Visits", scoped: { algorithm in
                let value = algorithm.sharedVar(_name: "value", initial: 0)
                let stable = Invariant { value == 0 }
                Each(nodes, scoped: { member, process in
                    let visited = process.localVar(_name: "visited", initial: false)
                    Do(Step.visit) {
                        Assign(visited, to: true)
                        Goto(Step.visit)
                    }
                    let unvisited = Invariant { visited == false }
                    let all = Validation(label: "All") { Bind(nodes, to: Set<Int>([1, 2])) }.expect(unvisited, .violated)
                    all
                })
                let selected = Validation(label: "Selected") { Bind(nodes, to: Set<Int>([1, 2])) }.checking(only: [stable, top])
                stable
                selected
            })
            visits
            top

        }
    }
}
