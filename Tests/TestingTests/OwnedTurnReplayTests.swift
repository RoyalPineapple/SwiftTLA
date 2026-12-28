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
        typealias Replay = SystemReplay<OwnedTurnProbe._SwiftTLASystem>
        let replay = try Replay(configuration: EmptyModelConfiguration(), turns: turns, cycleStart: trace.cycleStart,
                                property: .atMostOne)
        var machine = replay.start
        try replay.run(&machine)
        let value = try machine._liveState
        #expect(value.outer.middle.leaf.position == .finish)
        #expect(value.outer.middle.leaf.phase == 2)
        #expect(value.outer.middle.code == 12 && value.outer.code == 12)
        #expect(value.batch == [1, 2])
        #expect(!value.atMostOne)
        print("OwnedTurn replay \(report)\nOwnedTurn replayed batch \(value.batch)")

        // A report uses its initial machine even for later edges. The recorded source
        // selects finish, and reset must not inherit any of the just-consumed outputs.
        let starts = try replay.start.successors()
        try #require(starts.count == 1)
        let ready = starts[0].machine
        func observed(_ source: Replay.Machine) throws -> MachineStep<Replay.Machine> {
            var steps: [MachineStep<Replay.Machine>] = []
            try TurnReceipt.recording(for: Replay.Machine.self) {
                try source.visitOutcomes(for: nil) { outcome in
                    if case .step(let step) = outcome { steps.append(step) }
                    return true
                }
            }
            guard steps.count == 1, let step = steps.first else {
                struct UnexpectedCount: Error { let actual: Int }
                throw UnexpectedCount(actual: steps.count)
            }
            return step
        }
        let finish = try observed(ready)
        #expect(try replay.start._recordedTurn(finish.action, from: ready.snapshot, to: finish.successor.snapshot) == nil)
        let recorded = try replay.start._recordedTurn(finish.action, from: ready.snapshot,
                                                       to: finish.successor.snapshot, receipt: finish.receipt)
        #expect(recorded == turns[2])
        let reset = try observed(machine)
        let returned = try #require(try replay.start._recordedTurn(reset.action, from: machine.snapshot,
                                                                  to: reset.successor.snapshot, receipt: reset.receipt))
        #expect(returned.call?.name == "reset")
        #expect(returned.events.moves.map { $0.path + "." + $0.action } == ["self.reset"])
        #expect(returned.events.moves.first?.output == nil)
        #expect(returned.events.queued.isEmpty && returned.events.delivered.isEmpty && returned.events.pending.isEmpty)
        #expect(reset.successor.snapshot == replay.start.snapshot)

        // Keep all three snapshots and the final finding intact. Losing an
        // intermediate occurrence must not cause replay to choose a new one.
        var missing = turns
        try #require(missing[1].choice != nil)
        missing[1].choice = nil
        let incomplete = try Replay(configuration: EmptyModelConfiguration(), turns: missing,
                                    cycleStart: nil, property: .atMostOne)
        var untouched = incomplete.start
        do {
            try incomplete.run(&untouched)
            Issue.record("Replay accepted a missing start receipt")
        } catch CounterexampleReplayError.turnMismatch(let step) {
            #expect(step == 1)
            #expect(untouched.snapshot == incomplete.start.snapshot)
        }

        // A stutter cannot emit a message, even one from the preceding turn.
        var stutter = try #require(try machine._recordedTurn(nil, from: machine.snapshot, to: machine.snapshot))
        stutter.emitted = [try #require(received.first)]
        let forged = try Replay(configuration: EmptyModelConfiguration(), turns: turns + [stutter],
                                cycleStart: 2, property: .atMostOne)
        var subject = forged.start
        do {
            try forged.run(&subject)
            Issue.record("Replay accepted an output on an implicit stutter")
        } catch CounterexampleReplayError.turnMismatch(let step) {
            #expect(step == 3)
        }

        // The valid prefix ends after start. The checker's replay must reject it as evidence of the violation.
        let prefix = try Replay(configuration: EmptyModelConfiguration(), turns: Array(turns.dropLast()),
                                cycleStart: nil, property: .atMostOne)
        var early = prefix.start
        do {
            try prefix.run(&early)
            Issue.record("A prefix ending before finish cannot establish the finding")
        } catch CounterexampleReplayError.findingMismatch(let step) {
            #expect(step == 1)
        }
    }
}
