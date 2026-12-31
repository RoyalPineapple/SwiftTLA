@testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct StructStateComparisonTests {
    @Test("a small model, a model with outputs and the largest single engine model")
    func compare() throws {
        try check(SwiftTLAEngineModels.PublicActionVerdict(configuredWith: .init()), states: 121, edges: 240)
        // Three states in a cycle, two promises: one strong, one weak.
        // The holder now supplies the graph and each group. Exercise all eight subsets of these same three states.
        var judge = SwiftTLAEngineModels.GroupJudge()
        judge.load(graph: .init(count: 3, offsets: [0, 1, 2, 3], targets: [2, 3, 1], initial: [1]),
                   fairness: .init(strong: [true, false], takes: [true, false, false, false, false, true],
                                   enabled: [true, true, false, true, true, false]))
        let groups = Set<Int>.all(subsetsOf: 1..<4)
        #expect(groups.count == 8)
        for group in groups {
            var next = judge
            let admitted = next._apply(.judge(group: group))
            try #require(admitted)
            #expect(next._said.count == 1)
            next._said.removeAll()
            #expect(next.structuralIdentity == judge.structuralIdentity)
        }
        try check(_CheckedSubject<ExplorationControlSelfCheck>(configuredWith: .init(budget: 3)), states: 136, edges: 173)
    }

    private func check<M: StateMachine>(_ start: M, states: Int, edges: Int) throws {
        let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: states,
                                          checking: .init(properties: [], checkDeadlock: false))
        let rows = graph.transitions
        #expect(rows.count == states)
        #expect(rows.values.reduce(0) { $0 + $1.count } == edges)
        for state in rows.keys {
            _ = try start.formalProjection(of: state)
        }
    }
}
