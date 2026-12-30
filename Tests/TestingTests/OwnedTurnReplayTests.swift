@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

struct OwnedTurnReplayTests {
    @Test func aSecondEventRefutesTheClaimInTheSameTurn() async throws {
        let report = try await #check(OwnedTurnProbe.self, claims: \.atMostOne, failing: \.atMostOne)
        try #require(report.outcome == .violated("atMostOne"))
        let trace = try #require(report.trace)
        try #require(trace.steps.count == 3)
        #expect(trace.cycleStart == nil)
        let turns = try trace.steps.map { step in try #require(step.turn) }
        #expect(turns[0].call == nil)
        #expect(turns[1].events.moves.first?.action == "start")
        #expect(turns[2].events.moves.first?.path == "outer.middle.leaf")
        #expect(turns[2].events.moves.first?.action == "finish")
        #expect(turns[0].events.moves.isEmpty)
        #expect(turns[1].events.moves.map(\.path) == ["self"])
        #expect(turns[1].events.moves.first?.output == nil)
        #expect(turns[1].call?.name == "start")
        #expect(turns[2].call?.name == "outer_middle_leaf_finish")

        // Each accessor drains the two outputs in order after its child returns.
        // The intermediate writes are visible even though only the final batch is stored.
        let moves = turns[2].events.moves
        #expect(moves.map(\.kind) == [.member, .handler, .handler, .handler, .handler, .handler, .handler])
        #expect(moves.map { $0.path + "." + $0.action } == [
            "outer.middle.leaf.finish",
            "outer.middle.leafSaid", "outer.middle.leafSaid",
            "outer.middleSaid", "outer.middleSaid",
            "self.receive", "self.receive"
        ])
        #expect(moves.first?.output == nil)
        let received = moves.compactMap(\.output)
        #expect(received.map(\.sender) == ["outer.middle.leaf", "outer.middle.leaf", "outer.middle", "outer.middle", "outer", "outer"])
        #expect(received.map(\.receiver) == ["outer.middle", "outer.middle", "outer", "outer", "self", "self"])
        #expect(received.map(\.effect) == ["first", "second", "first", "second", "first", "second"])
        #expect(turns.allSatisfy { $0.events.queued.isEmpty && $0.events.delivered.isEmpty && $0.events.pending.isEmpty })

        // Replay the grounded calls and snapshots from the reported trace. The production replay
        // selects native generated outcomes and checks the ordered handlers and the finding again.
        typealias Machine = _CheckedSubject<OwnedTurnProbe>
        let starts = try _CheckedSubject<OwnedTurnProbe>.initialMachines()
        let start = try Machine.replayStart(in: starts, matching: turns.first)
        var forgedStart = turns[0]
        forgedStart.emitted = [try #require(received.first)]
        do {
            _ = try Machine.replayStart(in: starts, matching: forgedStart)
            Issue.record("Replay accepted an output at the initial position")
        } catch CounterexampleReplayError.snapshotMismatch(let step) {
            #expect(step == 0)
        }

        var machine = start
        try machine.replay(afterStart: turns.dropFirst())
        try machine.validateFinding(.atMostOne, after: turns.count - 1)
        let value = try machine._liveState
        #expect(value.outer.middle.leaf.position == .finish)
        #expect(value.outer.middle.leaf.phase == 2)
        #expect(value.outer.middle.code == 12 && value.outer.code == 12)
        #expect(value.batch == [1, 2])
        #expect(!value.atMostOne)
        print("OwnedTurn replay \(report)\nOwnedTurn replayed batch \(value.batch)")

        // A report uses its initial machine even for later edges. The recorded source
        // selects finish, and reset must not inherit any of the just-consumed outputs.
        let firstSteps = try start.successors()
        try #require(firstSteps.count == 1)
        let ready = firstSteps[0].machine
        func observed(_ source: Machine) throws -> MachineStep<Machine> {
            var steps: [MachineStep<Machine>] = []
            try source.visitOutcomes(for: nil) { outcome in
                if case .step(let step) = outcome { steps.append(step) }
                return true
            }
            guard steps.count == 1, let step = steps.first else {
                struct UnexpectedCount: Error { let actual: Int }
                throw UnexpectedCount(actual: steps.count)
            }
            return step
        }
        let finish = try observed(ready)
        #expect(try start._recordedTurn(finish.action, from: ready.snapshot, to: finish.successor.snapshot) == nil)
        let recorded = try start._recordedTurn(finish.action, from: ready.snapshot,
                                                to: finish.successor.snapshot, receipt: finish.receipt)
        #expect(recorded == turns[2])
        let reset = try observed(machine)
        let returned = try #require(try start._recordedTurn(reset.action, from: machine.snapshot,
                                                           to: reset.successor.snapshot, receipt: reset.receipt))
        #expect(returned.call?.name == "reset")
        #expect(returned.events.moves.map { $0.path + "." + $0.action } == ["self.reset"])
        #expect(returned.events.moves.first?.output == nil)
        #expect(returned.events.queued.isEmpty && returned.events.delivered.isEmpty && returned.events.pending.isEmpty)
        #expect(reset.successor.snapshot == start.snapshot)

        // Keep all three snapshots and the final finding intact. Losing an
        // intermediate occurrence must not cause replay to choose a new one.
        var missing = turns
        try #require(missing[1].choice != nil)
        missing[1].choice = nil
        var untouched = start
        do {
            try untouched.replay(afterStart: missing.dropFirst())
            Issue.record("Replay accepted a missing start receipt")
        } catch CounterexampleReplayError.turnMismatch(let step) {
            #expect(step == 1)
            #expect(untouched.snapshot == start.snapshot)
        }

        // A finite record cannot invent a stutter, even at the final state.
        var stutter = try #require(try machine._recordedTurn(nil, from: machine.snapshot, to: machine.snapshot))
        stutter.emitted = [try #require(received.first)]
        var subject = start
        do {
            try subject.replay(afterStart: (turns + [stutter]).dropFirst())
            Issue.record("Replay accepted an output on an implicit stutter")
        } catch CounterexampleReplayError.malformedTrace(let step) {
            #expect(step == 3)
            #expect(subject.snapshot == machine.snapshot)
        }

        // A forged output on the real finish must leave the valid start committed.
        var forged = turns
        forged[2].emitted = stutter.emitted
        var committed = start
        try expectTurnMismatch(at: 2) {
            try committed.replay(afterStart: forged.dropFirst())
        }
        #expect(committed.snapshot == ready.snapshot)

        // The valid prefix ends after start. The checker's replay must reject it as evidence of the violation.
        var early = start
        do {
            try early.replay(afterStart: turns.dropFirst().dropLast())
            try early.validateFinding(.atMostOne, after: turns.count - 2)
            Issue.record("A prefix ending before finish cannot establish the finding")
        } catch CounterexampleReplayError.findingMismatch(let step) {
            #expect(step == 1)
        }
    }
}
