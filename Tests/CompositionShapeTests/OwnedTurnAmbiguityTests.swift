@_spi(Checking) @testable import SwiftTLA
import Testing

struct OwnedTurnAmbiguityTests {
    private typealias Machine = ReplaySignalHolder.Machine

    /// Observe the real alternatives before the successor projection collapses equal arrivals.
    /// The empty handler leaves no state field from which a recorder could recover its input.
    private func record(_ action: Machine.Action, consumed: [String], escaped: [[String]] = [[], []]) throws -> RecordedTurn? {
        let source = try Machine.makeMachine()
        let effects = Locked<[String]>([])
        let outcomes = try _TakenOutputs.watching({ output, _ in
            effects.withLock { $0.append(output.baseName) }
        }) {
            try source._liveInputOutcomes(action)
        }
        try #require(outcomes.count == 2)
        let arrival = outcomes[0].machine.snapshot
        #expect(arrival != source.snapshot)
        #expect(outcomes[1].machine.snapshot == arrival)
        #expect(effects.withLock { $0 } == consumed)
        #expect(outcomes.map { $0.requests.map(\.baseName) } == escaped)
        return try source._recordedTurn(action, from: source.snapshot, to: arrival)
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
