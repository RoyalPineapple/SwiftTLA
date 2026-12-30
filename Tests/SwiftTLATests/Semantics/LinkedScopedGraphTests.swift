@testable import SwiftTLA
import Testing

struct LinkedScopedGraphTests {
    private typealias Edge = LinkedGraph.Edge
    private typealias Row = LinkedGraph.Row

    private let ask = FormalActionCall(name: "reserve", arguments: [.int(1)])
    private let refusedReserve = FormalActionCall(name: "reserve", arguments: [.int(99)])
    private let restock = FormalActionCall(name: "restock", arguments: [.int(1)])
    private let refusedRestock = FormalActionCall(name: "restock", arguments: [.int(99)])

    private func message(_ name: String, _ value: Int) -> TransitionEffectObservation {
        TransitionEffectObservation(value, named: name, fields: [.init("value", value)])
    }

    private func edge(_ target: Int, move: LinkedInteraction.Move, outputs: [TransitionEffectObservation] = []) -> Edge {
        .init(label: .init(role: "inventory", copy: nil, move: move, outputs: outputs), target: target)
    }

    private var batch: [TransitionEffectObservation] {
        [message("event", 2), message("event", 1)]
    }

    private func node(operations: Set<String>?, selection: Set<Int> = [2]) -> LinkedNode {
        .init(path: "inventory", index: 0, starts: [],
              route: .init(role: "inventory", producers: [], receives: true, handler: nil,
                           dropped: [], capacity: 2, operations: operations),
              copies: false, bounds: [:], selection: selection, children: [], reason: nil,
              observations: { _, _, _ in .init(refused: [], failed: [], reached: [], idle: true) })
    }

    // Two initial variants execute an autonomous restock turn before a reserve.
    // The autonomous turns have identical ordered event batches but change the
    // next reply. An external restock can enter a mixed history unavailable to
    // the reserve-only owner. Terminal rows differ only in excluded observations.
    private var union: LinkedGraph {
        let start = LinkedObservation(refused: [refusedReserve, refusedRestock], failed: [9], reached: [], idle: false)
        let active = LinkedObservation(refused: [refusedRestock], failed: [], reached: [], idle: false)
        let done = LinkedObservation(refused: [refusedReserve], failed: [], reached: [2], idle: true)
        var extraDone = done
        extraDone.reached.insert(99)
        extraDone.refused.insert(refusedRestock)
        return .init(starts: [0, 2], rows: [
            Row(observation: start, edges: [edge(1, move: .inside(1, restock), outputs: batch), edge(3, move: .input(restock))]),
            Row(observation: active, edges: [edge(4, move: .input(ask), outputs: [message("reply", 1)])]),
            Row(observation: start, edges: [edge(5, move: .inside(1, restock), outputs: batch), edge(3, move: .input(restock))]),
            Row(observation: active, edges: [edge(7, move: .input(ask), outputs: [message("reply", 99)])]),
            Row(observation: extraDone, edges: []),
            Row(observation: active, edges: [edge(6, move: .input(ask), outputs: [message("reply", 2)])]),
            Row(observation: done, edges: []),
            Row(observation: done, edges: [])
        ], complete: true)
    }

    @Test("Narrowing removes mixed histories and excluded refusals, but keeps autonomous moves and exact reply batches")
    func reserveScope() throws {
        let (scoped, original) = try union.restricted(to: node(operations: ["reserve"]))
        #expect(Set(original) == [0, 1, 2, 4, 5, 6])
        let ids = Dictionary(uniqueKeysWithValues: original.enumerated().map { ($0.element, $0.offset) })
        let first = try #require(ids[0])
        let second = try #require(ids[2])
        let afterFirst = try #require(ids[1])
        let afterSecond = try #require(ids[5])
        let doneFirst = try #require(ids[4])
        let doneSecond = try #require(ids[6])
        #expect(scoped.starts == [first, second])
        #expect(first != second)
        #expect(scoped.rows[first].edges == [edge(afterFirst, move: .inside(1, restock), outputs: batch)])
        #expect(scoped.rows[second].edges == [edge(afterSecond, move: .inside(1, restock), outputs: batch)])
        #expect(scoped.rows[afterFirst].edges == [edge(doneFirst, move: .input(ask), outputs: [message("reply", 1)])])
        #expect(scoped.rows[afterSecond].edges == [edge(doneSecond, move: .input(ask), outputs: [message("reply", 2)])])
        #expect(scoped.rows.allSatisfy { !$0.observation.refused.contains(refusedRestock) })
        #expect(scoped.rows[first].observation.refused == [refusedReserve])
        #expect(scoped.rows[first].observation.failed.isEmpty)
        #expect(scoped.rows[doneFirst].observation.reached == [2])
        #expect(scoped.rows[doneSecond].observation.reached == [2])
        #expect(scoped.rows[doneFirst].edges.isEmpty && scoped.rows[doneSecond].edges.isEmpty)

        let relation = try scoped.partition(budget: defaultCheckStateLimit)
        #expect(relation.defect(in: scoped) == nil)
        #expect(relation.rows.count == 5)
        #expect(relation.mapping[first] != relation.mapping[second])
        #expect(relation.mapping[afterFirst] != relation.mapping[afterSecond])
        #expect(relation.mapping[doneFirst] == relation.mapping[doneSecond])
        #expect(relation.starts.count == 2)
    }

    @Test("An empty external input domain retains internal progress while an unknown domain keeps all input histories")
    func narrowAndUnknown() throws {
        let (silent, indices) = try union.restricted(to: node(operations: []))
        #expect(Set(indices) == [0, 1, 2, 5])
        #expect(silent.starts.count == 2)
        #expect(silent.rows.allSatisfy { $0.observation.refused.isEmpty })
        #expect(silent.rows.flatMap(\.edges).count == 2)
        #expect(silent.rows.flatMap(\.edges).allSatisfy {
            $0.label.move == .inside(1, restock) && $0.label.outputs == batch
        })
        let reduced = try silent.partition(budget: defaultCheckStateLimit)
        #expect(reduced.rows.count == 2)
        #expect(reduced.starts.count == 1)
        #expect(reduced.defect(in: silent) == nil)

        let (wide, order) = try union.restricted(to: node(operations: nil, selection: [2, 9, 99]))
        #expect(Set(order) == Set(union.rows.indices))
        let lookup = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        let first = try #require(lookup[0])
        let mixed = try #require(lookup[3])
        let mixedEnd = try #require(lookup[7])
        #expect(wide.rows[first].observation.refused == [refusedReserve, refusedRestock])
        #expect(wide.rows[first].observation.failed == [9])
        #expect(wide.rows[first].edges.contains(edge(mixed, move: .input(restock))))
        #expect(wide.rows[mixed].edges == [edge(mixedEnd, move: .input(ask), outputs: [message("reply", 99)])])
        let wideRelation = try wide.partition(budget: defaultCheckStateLimit)
        #expect(wideRelation.defect(in: wide) == nil)
    }
}
