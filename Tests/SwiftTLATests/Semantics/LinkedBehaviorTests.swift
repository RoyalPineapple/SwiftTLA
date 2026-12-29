@testable import SwiftTLA
import Foundation
import Testing

struct LinkedBehaviorTests {
    private func material(_ order: [Int], reply: Int = 2, duplicate: Bool = false)
        throws -> (graph: LinkedGraph, keys: [TLAStateProjection]) {
        var indices: [Int: Int] = [:]
        for (index, state) in order.enumerated() { indices[state] = index }
        func target(_ state: Int) throws -> Int {
            guard let index = indices[state] else { throw LinkedPlanError.invalid }
            return index
        }
        let observation = LinkedObservation(refused: [], failed: [], reached: [], idle: true)
        func edge(_ destination: Int, _ replies: [Int]) throws -> LinkedGraph.Edge {
            let outputs = replies.map { TransitionEffectObservation($0, named: "reply", fields: [.init("result", $0)]) }
            return .init(label: .init(role: "service", copy: nil, move: .input(.init(name: "request")), outputs: outputs),
                         target: try target(destination))
        }
        let rows = try order.map { state -> LinkedGraph.Row in
            let edges: [LinkedGraph.Edge]
            switch state {
            case 0:
                edges = try [edge(2, [1, reply]), edge(2, [reply, 1])]
            case 1:
                edges = try [edge(2, [reply, 1]), edge(2, [1, reply]), edge(2, [reply, 1])]
            case 2:
                edges = try [edge(3, [0])]
            default:
                edges = []
            }
            return .init(observation: observation, edges: edges)
        }
        let first = try target(0)
        let starts = duplicate ? Set([first, try target(1)]) : Set([first])
        let graph = LinkedGraph(starts: starts, rows: rows, complete: true)
        let token = try #require(TLAStateProjection.Token(validating: "privateBit"))
        let keys = try order.map { try TLAStateProjection(validating: [.init(token: token, value: .int($0))]) }
        return (graph, keys)
    }

    private func archive(_ order: [Int], reply: Int = 2, duplicate: Bool = false) throws -> LinkedArchive {
        let captured = try material(order, reply: reply, duplicate: duplicate)
        let relation = try captured.graph.partition(budget: defaultCheckStateLimit)
        return try LinkedArchive(keys: captured.keys, graph: captured.graph, relation: relation)
    }

    @Test("Behavior identity ignores discovery order and an irrelevant private state")
    func canonicalOrdering() throws {
        let original = try archive([0, 2, 3])
        let expanded = try archive([3, 1, 2, 0], duplicate: true)
        let first = try original.validated().evidence
        let second = try expanded.validated().evidence
        #expect(original.rows.count == 3)
        #expect(expanded.rows.count == 4)
        #expect(Set(second.classes).count == 3)
        #expect(first.data == second.data)
        #expect(first.classes == [second.classes[3], second.classes[2], second.classes[0]])
        #expect(second.classes[1] == second.classes[3])

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let restored = try JSONDecoder().decode(LinkedArchive.self, from: encoder.encode(expanded))
        let roundTrip = try restored.validated().evidence
        #expect(second.data == roundTrip.data)
        #expect(second.classes == roundTrip.classes)
    }

    @Test("A different reply changes behavior even when the class counts match")
    func changedReply() throws {
        let first = try archive([0, 2, 3]).validated().evidence
        let second = try archive([0, 2, 3], reply: 5).validated().evidence
        #expect(Set(first.classes).count == Set(second.classes).count)
        #expect(first.data != second.data)
    }

    @Test("Exact archive rebinding remaps row order, targets, starts and labeled edge sets")
    func exactRebinding() throws {
        let stored = try archive([0, 1, 2, 3], duplicate: true).validated().evidence
        var captured = try material([3, 1, 0, 2], duplicate: true)
        // The middle start contains two identical labeled edges. Traversal
        // order and duplicate occurrences must have no bearing on the set.
        captured.graph.rows[2].edges.reverse()
        captured.graph.rows[1].edges.removeLast()
        let order = try stored.checkedOrder(graph: captured.graph, keys: captured.keys)
        #expect(order == [2, 1, 3, 0])
        let oldKeys = stored.projections
        #expect(order.map { captured.keys[$0] } == oldKeys)
    }

    @Test("Exact archive rebinding rejects a changed reply even when class counts agree")
    func rebindChangedReply() throws {
        let stored = try archive([0, 1, 2, 3], duplicate: true).validated().evidence
        let changed = try material([3, 1, 2, 0], reply: 5, duplicate: true)
        let partition = try changed.graph.partition(budget: defaultCheckStateLimit)
        #expect(Set(partition.mapping).count == Set(stored.classes).count)
        #expect(throws: LinkedPlanError.self) {
            _ = try stored.checkedOrder(graph: changed.graph, keys: changed.keys)
        }
    }

    @Test("Exact archive rebinding checks starts, key uniqueness, refusals and both edge directions")
    func rebindMalformedEvidence() throws {
        let stored = try archive([0, 1, 2, 3], duplicate: true).validated().evidence
        let captured = try material([3, 1, 2, 0], duplicate: true)
        var graph = captured.graph
        graph.starts.remove(1)
        #expect(throws: LinkedPlanError.self) {
            _ = try stored.checkedOrder(graph: graph, keys: captured.keys)
        }

        graph = captured.graph
        graph.rows[3].observation.refused.insert(.init(name: "request", arguments: [.int(99)]))
        #expect(throws: LinkedPlanError.self) {
            _ = try stored.checkedOrder(graph: graph, keys: captured.keys)
        }

        graph = captured.graph
        graph.rows[3].edges.removeFirst()
        #expect(throws: LinkedPlanError.self) {
            _ = try stored.checkedOrder(graph: graph, keys: captured.keys)
        }

        graph = captured.graph
        let invented = try #require(graph.rows[2].edges.first)
        graph.rows[0].edges.append(invented)
        #expect(throws: LinkedPlanError.self) {
            _ = try stored.checkedOrder(graph: graph, keys: captured.keys)
        }

        var duplicateKeys = captured.keys
        duplicateKeys[0] = duplicateKeys[1]
        #expect(throws: LinkedPlanError.self) {
            _ = try stored.checkedOrder(graph: captured.graph, keys: duplicateKeys)
        }
    }

}
