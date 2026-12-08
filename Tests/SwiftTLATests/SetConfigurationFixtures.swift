import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SetConfiguredMachine {
    struct State { var selected: Set<Int> = Set<Int>([]) }
    struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([1]), Set<Int>([1, 2, 3])])) let nodes: Set<Int>
        @TLADomain(from: \Configuration.nodes, { nodes in IntRange(1, through: nodes.cardinality) }) let quorum: Int
    }
    enum Action: String, CaseIterable, Sendable { case adopt, Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SetConfiguredMachine") { state, config in
            let selection = Algorithm(label: "Selection") {
                Do(Action.adopt, when: state.selected.isEmpty) {
                    state.selected.set(config.nodes)
                    Goto(Action.adopt)
                }
            }
            selection
            Invariant("Members") { state.selected.isSubset(of: config.nodes) }
            Reachable("Quorum") { state.selected.cardinality >= config.quorum }
            let oneNode = SwiftTLA.Validation(label: "One node") {
                Bind(config.nodes, to: Set<Int>([1]))
                Bind(config.quorum, to: 1)
            }.expectDeadlock(.violated)
            oneNode
            let threeNodes = SwiftTLA.Validation(label: "Three nodes") {
                Bind(config.nodes, to: Set<Int>([1, 2, 3]))
                Bind(config.quorum, to: 2)
            }.expectDeadlock(.violated)
            threeNodes
        }
    }
}

struct CollidingSetMember: TLAValueType, Hashable {
    let id: Int
    static var defaultValue: Self { .init(id: 0) }
    var tlaValue: TLAValue { .int(0) }
    init(id: Int) { self.id = id }
    init?(formalValue: TLAValue) { self.id = 0 }
}
