@_spi(Checking) @testable import SwiftTLA
import Testing

struct OwnedTurnAmbiguityTests {
    private typealias Machine = ReplaySignalHolder.Interleaving

    /// Observe the real alternatives before the successor projection collapses equal arrivals.
    /// The empty handler leaves no state field from which a recorder could recover its input.
    private func record(_ action: Machine.Action, consumed: [String], escaped: [[String]] = [[], []]) throws -> RecordedTurn? {
        let source = try Machine.makeMachine()
        var alternatives: [MachineStep<Machine>] = []
        try TurnReceipt.recording(for: Machine.self) {
            try source.visitOutcomes(for: action) { event in
                if case .step(let step) = event { alternatives.append(step) }
                return true
            }
        }
        try #require(alternatives.count == 2)
        let arrival = alternatives[0].successor.snapshot
        #expect(arrival != source.snapshot)
        #expect(alternatives[1].successor.snapshot == arrival)
        #expect(try source._recordedTurn(action, from: source.snapshot, to: arrival) == nil)
        let turns = try alternatives.map { step in
            try #require(try source._recordedTurn(action, from: source.snapshot, to: arrival, receipt: step.receipt))
        }
        #expect(turns.flatMap { $0.events.moves.compactMap { $0.output?.effect } } == consumed)
        #expect(alternatives.map { $0.outputs.map(\.baseName) } == escaped)
        #expect(turns.map { ($0.emitted ?? []).map(\.effect) } == escaped)
        let equivalent = turns[0].events == turns[1].events && turns[0].emitted == turns[1].emitted
        return equivalent ? turns[0] : nil
    }

    @Test func aDifferentHandledOutputCannotBeChosenByEnumerationOrder() throws {
        #expect(try record(.choose(reverse: false), consumed: ["a", "b"]) == nil)
        #expect(try record(.choose(reverse: true), consumed: ["b", "a"]) == nil)
    }

    @Test func theSameTwoHandledOutputsCanArriveInDifferentOrders() throws {
        #expect(try record(.order, consumed: ["a", "b", "b", "a"]) == nil)
    }

    @Test func theOrderOfEscapingOutputsMattersEvenWithIdenticalHandlers() throws {
        let batches = [["first", "second"], ["second", "first"]]
        #expect(try record(.publish, consumed: ["a", "a"], escaped: batches) == nil)
    }

    @Test func equivalentObservationsStillHaveOneExplanation() throws {
        let batches = [["first", "second"], ["first", "second"]]
        let result = try record(.same, consumed: ["a", "a"], escaped: batches)
        let turn = try #require(result)
        #expect(turn.events.moves.map(\.action) == ["same", "discard"])
        #expect(turn.events.moves.last?.output?.effect == "a")
    }
}
