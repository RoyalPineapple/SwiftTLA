@testable import SwiftTLA
import Testing

struct LinkedRelationTests {
    typealias Row = LinkedGraph.Row
    typealias Edge = LinkedGraph.Edge
    let ask = FormalActionCall(name: "ask")
    var ready: LinkedObservation { .init(refused: [], failed: [], reached: [], idle: true) }

    func edge(_ target: Int, _ replies: [Int] = [1, 2], copy: Int = 1) -> Edge {
        let batch = replies.map { TransitionEffectObservation($0, named: "reply", fields: [.init("count", $0)]) }
        return .init(label: .init(role: "peer", copy: copy, move: .input(ask), outputs: batch), target: target)
    }

    var graph: LinkedGraph {
        .init(starts: [0, 1], rows: [
            Row(observation: ready, edges: [edge(0), edge(1)]),
            Row(observation: ready, edges: [edge(1)])
        ], complete: true)
    }

    var merged: LinkedRelation {
        .init(mapping: [0, 0], starts: [0], rows: [Row(observation: ready, edges: [edge(0)])])
    }

    @Test("Exact observations and both directions, including each nonrepresentative state")
    func malformed() throws {
        #expect(merged.defect(in: graph) == nil)
        let reduced = try graph.partition(budget: defaultCheckStateLimit)
        #expect(reduced.mapping == [0, 0])
        #expect(reduced.defect(in: graph) == nil)
        var candidate = merged
        candidate.starts = []
        #expect(candidate.defect(in: graph) == .scope)
        candidate = merged
        candidate.mapping = [0, 1]
        #expect(candidate.defect(in: graph) == .scope)
        candidate = merged
        candidate.rows.append(merged.rows[0])
        #expect(candidate.defect(in: graph) == .scope)
        var input = graph
        input.complete = false
        #expect(merged.defect(in: input) == .scope)
        input = graph
        input.rows[1].observation.failed = [2]
        #expect(merged.defect(in: input) == .observation(1))
        input = graph
        input.rows[1].edges = []
        #expect(merged.defect(in: input) == .invented(1, edge(0)))
        for corrupt in [[], [edge(0, [])], [edge(0, [2, 1])], [edge(0, [1, 2, 2])],
                        [edge(0, [1, 3])], [edge(0, copy: 2)], [edge(1)]] {
            candidate = merged
            candidate.rows[0].edges = corrupt
            #expect(candidate.defect(in: graph) == .missing(0, edge(0)))
        }
    }

    @Test("Dense nondeterministic rows preserve projected targets and ordered reply batches")
    func denseRows() {
        let count = 1_024
        let first = (1...count).flatMap { number in
            [edge(2, [number, 0]), edge(3, [number, 0]), edge(4, [number, 0])]
        }
        let second = (1...count).flatMap { number in
            [edge(3, [number, 0]), edge(5, [number, 0])]
        }
        let quotient = (1...count).flatMap { number in
            [edge(1, [number, 0]), edge(2, [number, 0])]
        }
        let terminal = Row(observation: ready, edges: [])
        let input = LinkedGraph(starts: [0, 1], rows: [
            Row(observation: ready, edges: first), Row(observation: ready, edges: second),
            terminal, terminal, terminal, terminal
        ], complete: true)
        let relation = LinkedRelation(mapping: [0, 0, 1, 1, 2, 2], starts: [0], rows: [
            Row(observation: ready, edges: quotient), terminal, terminal
        ])
        #expect(relation.defect(in: input) == nil)

        var changed = input
        let reversed = edge(5, [0, count])
        changed.rows[1].edges[second.count - 1] = reversed
        #expect(relation.defect(in: changed) == .missing(1, reversed))

        changed = input
        changed.rows[1].edges[second.count - 1] = edge(3, [count, 0])
        #expect(relation.defect(in: changed) == .invented(1, edge(2, [count, 0])))

        var candidate = relation
        candidate.rows[0].edges[quotient.count - 1] = edge(1, [count, 0])
        #expect(candidate.defect(in: input) == .missing(0, edge(4, [count, 0])))
    }

    @Test("A refusal after the first identical reply distinguishes both starts")
    func histories() throws {
        var refused = ready
        refused.refused = [ask]
        let input = LinkedGraph(starts: [0, 1], rows: [
            Row(observation: ready, edges: [edge(2)]), Row(observation: ready, edges: [edge(3)]),
            Row(observation: ready, edges: [edge(3)]), Row(observation: refused, edges: [])
        ], complete: true)
        let bad = LinkedRelation(mapping: [0, 0, 1, 1], starts: [0], rows: [
            Row(observation: ready, edges: [edge(1)]), Row(observation: ready, edges: [edge(1)])
        ])
        #expect(bad.defect(in: input) == .observation(3))
        let relation = try input.partition(budget: defaultCheckStateLimit)
        #expect(relation.mapping == [0, 1, 1, 2])
        #expect(relation.defect(in: input) == nil)
    }

    @Test("A silent retry cannot be merged with a stop")
    func noHiding() throws {
        var input = graph
        let tick = LinkedInteraction(role: "peer", copy: nil, move: .inside(1, .init(name: "retry")), outputs: [])
        input.rows[0].edges = [Edge(label: tick, target: 0)]
        input.rows[1].edges = []
        #expect(try input.partition(budget: defaultCheckStateLimit).mapping == [0, 1])
    }
}
