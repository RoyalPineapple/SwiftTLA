@testable import SwiftTLA
import Foundation
import Testing

struct LinkedBehaviorTests {
    private func archive(_ order: [Int], reply: Int = 2, duplicate: Bool = false) throws -> LinkedArchive {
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
        let relation = try graph.partition()
        let token = try #require(TLAStateProjection.Token(validating: "privateBit"))
        let keys = try order.map { try TLAStateProjection(validating: [.init(token: token, value: .int($0))]) }
        return try LinkedArchive(keys: keys, graph: graph, relation: relation)
    }

    @Test("Behavior identity ignores discovery order and an irrelevant private state")
    func canonicalOrdering() throws {
        let original = try archive([0, 2, 3])
        let expanded = try archive([3, 1, 2, 0], duplicate: true)
        let first = try original.canonicalBehavior()
        let second = try expanded.canonicalBehavior()
        #expect(original.rows.count == 3)
        #expect(expanded.rows.count == 4)
        #expect(Set(second.classes).count == 3)
        #expect(first.data == second.data)
        #expect(first.classes == [second.classes[3], second.classes[2], second.classes[0]])
        #expect(second.classes[1] == second.classes[3])

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let restored = try JSONDecoder().decode(LinkedArchive.self, from: encoder.encode(expanded))
        let roundTrip = try restored.canonicalBehavior()
        #expect(second.data == roundTrip.data)
        #expect(second.classes == roundTrip.classes)
    }

    @Test("A different reply changes behavior even when the class counts match")
    func changedReply() throws {
        let first = try archive([0, 2, 3]).canonicalBehavior()
        let second = try archive([0, 2, 3], reply: 5).canonicalBehavior()
        #expect(Set(first.classes).count == Set(second.classes).count)
        #expect(first.data != second.data)
    }
}
