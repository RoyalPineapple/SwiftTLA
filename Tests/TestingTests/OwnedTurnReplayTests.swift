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
        let received = turns[2].events.moves.filter { $0.path == "self" && $0.kind == .handler }
        #expect(received.compactMap { $0.output?.effect } == ["first", "second"])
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
