import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SetConfiguredMachine {
    @_FixtureState struct State { var selected: Set<Int> = Set<Int>([]) }
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([1]), Set<Int>([1, 2, 3])])) let nodes: Set<Int>
        @TLADomain(from: \Configuration.nodes, { nodes in IntRange(1, through: nodes.cardinality) }) let quorum: Int
    }
    enum Action: String, CaseIterable, Sendable { case adopt, Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SetConfiguredMachine") { state, config in
            Algorithm("selection", label: "Selection") {
                Do(Action.adopt, when: state.selected.isEmpty) {
                    state.selected.set(config.nodes)
                    Goto(Action.adopt)
                }
            }
            Invariant("Members") { state.selected.isSubset(of: config.nodes) }
            Reachable("Quorum") { state.selected.cardinality >= config.quorum }
            Validation("oneNode", label: "One node") {
                Bind(config.nodes, to: Set<Int>([1]))
                Bind(config.quorum, to: 1)
            }.expectDeadlock(.violated)
            Validation("threeNodes", label: "Three nodes") {
                Bind(config.nodes, to: Set<Int>([1, 2, 3]))
                Bind(config.quorum, to: 2)
            }.expectDeadlock(.violated)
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
