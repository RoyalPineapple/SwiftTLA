@_spi(Checking) @testable import SwiftTLA
import Testing

struct OwnedCheckerAuditTests {
    @Test func checkerSeesExactlyTwoStatesAndTwoMoves() throws {
        typealias Root = _CheckedSubject<LampRoom>
        let starts = try Root.initialMachines()
        let report = try CheckRequest<Root>("LampRoom", checking: [], deadlock: nil,
            starts: { _ in starts }).checkReport(maximumStates: 8)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Checking stopped before exhaustion")
            return
        }
        #expect(graph.stateCount == 2)
        #expect(graph.edgeCount == 2)
        #expect(graph.states.allSatisfy { $0.owned != nil })
    }

    @Test func pureOwnedCompositionHasNoLinkedReductionNodes() throws {
        typealias Root = _CheckedSubject<LampRoom>
        let starts = try Root.initialMachines()
        let request = CheckRequest<Root>("LampRoom", checking: [], deadlock: nil,
            starts: { _ in starts })
        let plan = try request.linkedSearch(initial: starts, maximumStates: 8)
        #expect(plan.roles.isEmpty)
    }
}

extension OwnedCheckerAuditTests {
    /// Removing 1111 from Init leaves every reachable state and edge intact.
    /// Check the starts separately, in the order the author's init makes its choices.
    @Test func independentStartsAndEveryAdvance() throws {
        typealias Root = _CheckedSubject<ChosenStore>
        func row(_ snapshot: Root) throws -> [Int] {
            let chosen = snapshot.owned as? ChosenStore
            let model = try #require(chosen)
            return [model.place, model.shelf.pick, model.shelf.limit.value, model.other.value,
                    model.shelf.end, model.shelf.limit.end, model.other.end]
        }
        let starts = try Root.initialMachines()
        // The author's init makes its choices in this order, first slowest: shelf limit, shelf pick, other limit, place.
        let expected: [[Int]] = (0..<16).map { bits in
            [bits % 2, bits / 4 % 2, bits / 8, bits / 2 % 2, 7, 7, 5]
        }
        let actual = try starts.map { try row($0.snapshot) }
        #expect(actual == expected)
        let request = CheckRequest<Root>("ChosenStore", checking: [], deadlock: nil,
            starts: { _ in starts })
        let report = try request.checkReport(maximumStates: 100)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("The nested-start graph was truncated")
            return
        }
        #expect(try Set(graph.initialStates.map(row)) == Set(expected))
        #expect(graph.stateCount == 64)
        #expect(graph.edgeCount == 56)
        for before in graph.states {
            var next = try row(before)
            let moves = graph.transitions[before] ?? []
            if next[2] == 7 {
                #expect(moves.isEmpty)
            } else {
                try #require(moves.count == 1)
                #expect(moves[0].action == .advance)
                next[2] += 1
                #expect(try row(moves[0].target) == next)
            }
        }
    }
}
