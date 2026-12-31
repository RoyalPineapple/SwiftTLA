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

    @Test func theInputAndTheChildWriteAreBothAvailable() throws {
        let machine = try _CheckedSubject<ChildOnlyRoom>(configuredWith: .init())
        let start = try machine._liveState
        let turns = start._turnList
        try #require(turns.count == 2)
        var schedule = _TurnOrder()
        schedule.execution = LiveExecution(stepLimit: 1)
        var settled = machine
        try MachineRun.run(&settled, input: nil, schedule: &schedule) { _, _ in }
        #expect(!schedule.execution.inputCommitted && schedule.execution.committed == 1)
        #expect(!start.worker.lamp.on)
        #expect(try machine.isEnabled(.accept))

        let row = try machine.steps()
        #expect(row.map(\.action) == [.accept, ._inside_worker(._inside_self(.tick))])
        let input = try #require(row.first?.successor)
        let accepted = try input._liveState
        #expect(accepted.accepted && !accepted.worker.lamp.on)
        let next = try #require(row.last?.successor)
        let after = try next._liveState
        #expect(after.worker.lamp.on)
        #expect(!after.accepted)
        #expect(try next.isEnabled(.accept))
        #expect(settled.snapshot == next.snapshot)
        var selected = start
        let tick = try #require(turns.first { ChildOnlyRoom._ownedAction($0) == ._inside_worker(._inside_self(.tick)) })
        let ran = selected._take(tick)
        #expect(ran)
        #expect(selected.structuralIdentity == after.structuralIdentity)
    }

    @Test func childWriteGetsItsOwnCommitAfterTheInput() throws {
        var machine = try _CheckedSubject<ChildOnlyRoom>(configuredWith: .init())
        var schedule = _TurnOrder()
        var trace: [[Bool]] = []
        try MachineRun.run(&machine, input: .accept, schedule: &schedule, everyStep: true) { _, step in
            let model = try step._liveState
            trace.append([model.worker.lamp.on, model.accepted])
        }
        #expect(schedule.execution.inputCommitted && schedule.execution.committed == 1)
        #expect(trace == [[false, true], [true, true]])
    }

    @Test func actorLabelsOnlyTheSecondCommitAsInput() async throws {
        let start = try _CheckedSubject<ChildOnlyRoom>(configuredWith: .init())
        let log = StepLog<_CheckedSubject<ChildOnlyRoom>>()
        let actor = try await MachineActor(machine: start, observing: { log.append($0) }, handler: nil)
        // Actor construction settles the existing model before any send.
        #expect(log.all.count == 1)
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
