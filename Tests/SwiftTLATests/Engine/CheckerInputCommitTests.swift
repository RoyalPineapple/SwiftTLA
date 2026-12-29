@_spi(Checking) @testable import SwiftTLA
import Testing

struct CheckerInputCommitTests {
    private let arrival = Checker.StepInput.arrive(
        changed: .init(members: []), containsGoal: .init(members: []), permitted: true)
    private let state = StateID(number: 1)
    private let retained = Checker.StepInput.identity(seen: 1, moved: false)

    private func ready() throws -> CheckerRun {
        var run = CheckerRun(configuration: .init(budget: 3, goals: 1, invariants: 1,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 0))
        for input in [Checker.StepInput.start, arrival, .constraint(holds: true),
                      .observedGoals(found: .init(members: [false])), .safety(broken: .init(members: [false]))] {
            _ = try run.send(input)
        }
        let admitted = try run.send(.identity(seen: 0, moved: false))
        try #require(admitted == [.admitted(state: state)])
        let expand = try run.send(.initialsDone)
        try #require(expand == [.expand(state: state)])
        return run
    }

    // Rebuild the comparison prefix only after the attempt. Retaining a second
    // reference to the tested value can force a copy of the owner's storage.
    private func checker(_ run: CheckerRun) throws -> Checker {
        try #require(Mirror(reflecting: run).descendant("held", "model", "checker") as? Checker)
    }

    @Test("An in-range reply refused by the owned review preserves the earlier admission and its output")
    func refusedReply() throws {
        #expect(Checker._inputCommitsInPlace(retained))
        var run = try ready()
        var delivered: [Checker.Output] = [.expand(state: state)]
        do {
            delivered += try run.send(retained)
            Issue.record("Accepted an identity with no pending arrival")
        } catch is ComposedRefusal {}
        #expect(delivered == [.expand(state: state)])
        let model = try checker(run)
        let expected = try checker(ready())
        #expect(model._sameTurnState(as: expected))
        #expect(model.explore.exploration.discovered == 1)
        #expect(model.explore.occurrences == 0)
        #expect(model._said.isEmpty)
        #expect(model.explore._said.isEmpty)
        let lookup = try run.send(arrival)
        #expect(lookup == [.lookUpIdentity])
        let replies = try run.send(retained)
        #expect(replies == [.retained(state: state)])
        let request = try run.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        try #require(request == [.topology])
        let row = StateGraph(count: 1, offsets: [0, 1], targets: [1], initial: [1])
        _ = try run.send(.sealed(graph: row, projected: []))
        #expect(run.exploredGraph == row)
    }
}
