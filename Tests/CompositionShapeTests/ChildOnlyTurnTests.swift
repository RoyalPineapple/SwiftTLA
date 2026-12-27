@_spi(Checking) @testable import SwiftTLA
import Testing

struct ChildOnlyTurnTests {
    @Test func aWriteBelowBothUnchangedProcessPositionsIsAMove() throws {
        let start = ChildOnlyRoom()
        let turns = start._turnList
        try #require(turns.count == 2)
        let tick = try #require(turns.first { ChildOnlyRoom._ownedAction($0) == ._inside_worker(._inside_self(.tick)) })
        let blocked = try #require(turns.first { ChildOnlyRoom._ownedAction($0) == ._inside_worker(._inside_self(.blocked)) })
        var raw = start
        let enabled = try raw._take(tick, includeStutters: true)
        #expect(enabled)
        #expect(raw.worker.lamp.on)
        #expect(raw._said.isEmpty)
        #expect(raw.structuralIdentity != start.structuralIdentity)

        var live = start
        let moved = live._take(tick)
        #expect(moved)
        #expect(live.worker.lamp.on)
        #expect(live.structuralIdentity == raw.structuralIdentity)
        let refused = live._take(tick)
        #expect(!refused)
        let inert = live._take(blocked)
        #expect(!inert)
        #expect(live.structuralIdentity == raw.structuralIdentity)
    }

    @Test func theRequestWaitsForTheOnlyMovingTurn() throws {
        let machine = try ChildOnlyRoom.Machine.makeMachine()
        let start = try machine._liveState
        let turns = start._turnList.filter(ChildOnlyRoom._holdsActions)
        try #require(turns.count == 2)
        let quiet = try _ModelRun(model: start).isQuiet(turns)
        #expect(!quiet)
        #expect(!start.worker.lamp.on)
        #expect(try !machine.isEnabled(.accept))

        var context = CheckingContext(registers: ChildOnlyRoom.Machine.CheckingRegisters())
        let row = try machine.steps(checking: &context)
        #expect(row.map(\.action) == [._inside_worker(._inside_self(.tick))])
        let next = try #require(row.first?.machine)
        let after = try next._liveState
        #expect(after.worker.lamp.on)
        #expect(!after.accepted)
        #expect(try next.isEnabled(.accept))
        #expect(try _ModelRun(model: after).isQuiet(turns))
        var selected = start
        let tick = try #require(turns.first { ChildOnlyRoom._ownedAction($0) == ._inside_worker(._inside_self(.tick)) })
        let ran = selected._take(tick)
        #expect(ran)
        #expect(selected.structuralIdentity == after.structuralIdentity)
    }

    @Test func childWriteGetsItsOwnCommitBeforeTheInput() throws {
        var machine = try ChildOnlyRoom.Machine.makeMachine()
        var committed = 0
        var trace: [[Bool]] = []
        let ran = try machine._liveRunOnModel(.accept, everyStep: true, guarded: true, committed: &committed) { _, step in
            let model = try step._liveState
            trace.append([model.worker.lamp.on, model.accepted])
        }
        #expect(ran)
        #expect(committed == 2)
        #expect(trace == [[true, false], [true, true]])
    }

    @Test func actorLabelsOnlyTheSecondCommitAsInput() async throws {
        let start = try ChildOnlyRoom.Machine.makeMachine()
        let log = StepLog<ChildOnlyRoom.Machine>()
        let actor = try await MachineActor(machine: start, observing: { log.append($0) }, handler: nil)
        try await actor.send(.accept)
        let steps = log.all
        try #require(steps.count == 2)
        #expect(steps[0].input == nil)
        #expect(steps[0].before == start.snapshot)
        #expect(steps[0].before != steps[0].after)
        #expect(steps[0].after == steps[1].before)
        #expect(steps[1].input == .accept)
        let final = try await actor.model
        #expect(final.worker.lamp.on && final.accepted)
    }
}
