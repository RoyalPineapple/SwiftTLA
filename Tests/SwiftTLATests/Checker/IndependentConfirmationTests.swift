@testable import SwiftTLA
import Testing

struct IndependentConfirmationTests {
    private typealias Machine = ExactExplorationCounter

    @Test("The writer rejects a slot inconsistent with the committed arrival")
    func rejectCorruptRow() throws {
        let start = try Machine(validating: .init(value: 0))
        let other = try Machine(validating: .init(value: 1))
        var evidence = CheckedEvidence<Machine>()
        try evidence.admit(start.snapshot, id: 0, predecessor: nil)
        try evidence.admit(other.snapshot, id: 1, predecessor: nil)
        evidence.beginArrival(1, host: 3)
        do {
            try evidence.retain(.advance, snapshot: other.snapshot, redirected: false, local: 1,
                                source: 0, target: 2, ordinal: 1, choice: nil)
            Issue.record("The destination has not been admitted")
        } catch GraphEvidenceError.invalidTopology {}
        do {
            try evidence.retain(.advance, snapshot: other.snapshot, redirected: false, local: 1,
                                source: 0, target: 0, ordinal: 1, choice: nil)
            Issue.record("The recorded destination disagrees with advance")
        } catch GraphEvidenceError.inconsistentArrival {}
        // Neither rejected attempt occupied a physical slot.
        try evidence.retain(.advance, snapshot: other.snapshot, redirected: false, local: 1,
                            source: 0, target: 1, ordinal: 1, choice: nil)
        try evidence.close(1)
        try evidence.close(2)
    }

    @Test("A locally consistent forged 1 to 1 row fails concrete confirmation with both states initial")
    func rejectLyingConfirmation() throws {
        let start = try Machine(validating: .init(value: 0))
        let other = try Machine(validating: .init(value: 1))
        let corrupted = StateGraph(count: 2, offsets: [0, 1, 1], targets: [1], initial: [1, 2])
        #expect(EngineGraphs.connects(1, from: 1, to: 1, in: corrupted))
        var replay = try ConcreteReplay(start)
        let actual = try replay.confirm(from: start.snapshot, action: .advance, target: start.snapshot, ordinal: 1, choice: nil)
        #expect(!actual)
        let lyingAnswer = true
        #expect(actual != lyingAnswer)
        var valid = try ConcreteReplay(start)
        #expect(try valid.confirm(from: start.snapshot, action: .advance, target: other.snapshot, ordinal: 1, choice: nil))
        #expect(try !valid.confirm(from: start.snapshot, action: .advance, target: other.snapshot, ordinal: 1, choice: nil))
    }

    @Test("A coherent forged slot reaches the real confirmation and retires without a verdict")
    func rejectForgedReceipt() throws {
        let start = try Machine(validating: .init(value: 0))
        let other = try Machine(validating: .init(value: 1))
        let roots = [start, other]
        var run = CheckerRun(configuration: .init(budget: 2, goals: 0, invariants: 0,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 1))
        var evidence = CheckedEvidence<Machine>()
        _ = try run.ask(.start)
        for (index, root) in roots.enumerated() {
            let input = try run.review(permitted: true, constraint: { true }, identity: { (nil, false) })
            try #require(input == .admitted(state: .init(number: index + 1)))
            try evidence.admit(root.snapshot, id: index, predecessor: nil)
        }
        _ = try run.ask(.initialsDone)
        // Falsify both the stored arrival and target. Local adjacency and start checks all pass.
        let response = try run.review(permitted: true, constraint: { true }, identity: { (0, false) })
        try #require(response == .retained(state: .init(number: 1)))
        evidence.beginArrival(1, host: 3)
        try evidence.retain(.advance, snapshot: start.snapshot, redirected: false, local: 1,
                            source: 0, target: 0, ordinal: 1, choice: nil)
        for source in 1...2 {
            try evidence.close(source)
            _ = try run.ask(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        }
        let question = try evidence.publish(to: &run, starts: roots)
        do {
            try evidence.close(3)
            Issue.record("A sealed graph accepted another row")
        } catch GraphEvidenceError.rowsSealed {}
        guard case .temporalClaim = question else { Issue.record("Missing temporal claim"); return }
        let bad = Checker.StepInput.judged(status: .violated, trace: Trace(path: [1], loop: [1], edges: [1]))
        var control = run
        let requested = try control.send(bad)
        try #require(requested == [.confirm(from: .init(number: 1), to: .init(number: 1), edge: 1)])
        let dishonest = try control.send(.stepped(taken: true))
        #expect(dishonest.contains { if case .temporalVerdict = $0 { return true }; return false })
        do {
            _ = try evidence.respond(bad, to: &run, starts: roots)
            Issue.record("The concrete operation moves to 2, despite the forged self-loop")
        } catch is ComposedRefusal {}
        #expect(run.answered == nil)
        for answer in [true, false] {
            #expect(throws: ComposedRefusal.self) { _ = try run.send(.stepped(taken: answer)) }
        }
        #expect(run.answered == nil)
    }

    @Test("Partial publication preserves repeated physical slots and pads only the unfinished suffix")
    func partial() throws {
        var rows = PhysicalRows()
        try rows.root(1)
        try rows.root(2)
        try rows.close(1)
        for slot in 1...3 { try rows.append(from: 2, to: 3, slot: slot) }
        let graph = try rows.finish(count: 3, complete: false)
        #expect(graph == StateGraph(count: 3, offsets: [0, 0, 3, 3], targets: [3, 3, 3], initial: [1, 2]))
    }
}
