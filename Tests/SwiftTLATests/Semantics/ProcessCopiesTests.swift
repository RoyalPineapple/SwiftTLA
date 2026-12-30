@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

struct ProcessCopiesTests {
    @Test("A hire can race either step of a running worker until its handler removes it")
    func owned() throws {
        var machine = try #require(OwnedShift.Interleaving.initialMachines(copies: ["workers": 2]).first)
        let ids = MemberID<ShiftWorker>.pool(2)
        try machine.step(.hire(id: ids[1]))
        #expect(machine.layout.count == 2)
        for _ in 0..<2 {
            var steps: [MachineStep<OwnedShift.Interleaving>] = []
            try TurnReceipt.recording {
                _ = try machine.visitVisible(for: nil) { step in
                    steps.append(step)
                    return true
                }
            }
            #expect(steps.filter { $0.inside == nil }.map(\.action) == [.hire(id: ids[0])])
            let worker = steps.filter { $0.inside != nil }
            try #require(worker.count == 1)
            let turn = worker[0]
            #expect(try machine.formalCall(for: turn.action).arguments.first == ids[1].tlaValue)
            let before = machine.snapshot
            machine = turn.successor
            let recorded = try machine._recordedTurn(turn.action, from: before, to: machine.snapshot, receipt: turn.receipt)
            #expect(recorded?.call?.arguments.first == ids[1].tlaValue)
        }
        #expect(machine.layout.count == 0)
        #expect(try machine._liveState.finished == 1)
        #expect(try machine.successors().count == 2)
    }

    @Test("Linked process turns interleave and the reply removes only the addressed worker")
    func linked() throws {
        var machine = try #require(LinkedShift.Interleaving.initialMachines(copies: ["workers": 2]).first)
        let ids = MemberID<ShiftWorker>.pool(2)
        try machine.step(.hire(id: ids[1]))
        try machine.step(machine.wires[1].delivery)
        try machine.step(.hire(id: ids[0]))
        #expect(machine.layout.runners == [[3, 5, 6], [4, 7, 8]])
        let (_, roster) = machine.schedulingRow(identifying: true)
        #expect(roster.addresses == machine.schedulingLayout(identifying: true).addresses)
        #expect(roster.runners == machine.layout.runners)
        let addresses = roster.addresses.compactMap { $0 }
        #expect(Set(addresses).count == 8)
        #expect(try (1...roster.count).map { try machine.routingSite($0) } == roster.addresses)
        #expect(addresses.filter { $0.copy == ids[1].number }.map(\.number) == [2, 4, 7, 8])
        for _ in 0..<2 {
            let turn = try #require(machine.successors().first { try machine.formalCall(for: $0.action).arguments.first == ids[1].tlaValue })
            try machine.step(turn.action)
        }
        #expect(machine.snapshot.queues.map(\.pending.count) == [0, 1, 1, 0])
        try machine.step(machine.wires[1].delivery)
        #expect(machine.layout.runners == [[2, 3, 4]])
        let (_, survivor) = machine.schedulingRow(identifying: true)
        #expect(survivor.addresses == machine.schedulingLayout(identifying: true).addresses)
        #expect(survivor.runners == machine.layout.runners)
        #expect(survivor.addresses.compactMap { $0 } == addresses.filter { $0.copy == ids[0].number })
        #expect(try machine._liveState.$workers[ids[0]] != nil)
        #expect(try machine._liveState.$workers[ids[1]] == nil)
    }

    @Test("An actor drains the linked process and receives its output")
    func actor() async throws {
        let actor = try await LinkedShift.Interleaving.Actor()
        let id = MemberID<ShiftWorker>()
        try await actor.send(.hire(id: id))
        try await actor.settle()
        let model = try await actor.model
        #expect(model.finished == 1)
        #expect(model.$workers[id] == nil)
    }
}

extension ProcessCopiesTests {
    @Test("Fair turns of distinct copies carry distinct obligations, even at the empty start")
    func fairCopies() throws {
        let start = try #require(OwnedShift.Interleaving.initialMachines(copies: ["workers": 2]).first)
        let conditions = try start.fairnessConditions()
        let ids = MemberID<ShiftWorker>.pool(2)
        var selected: [Set<String>] = []
        for id in ids {
            var machine = start
            try machine.step(.hire(id: id))
            var obligations = Set<String>()
            for _ in 0..<2 {
                let turns = try machine.successors().filter { step in
                    !ids.contains { step.action == .hire(id: $0) }
                }
                try #require(turns.count == 1)
                let turn = turns[0]
                let matching = conditions.filter { $0.matches(turn.action) }
                #expect(!matching.isEmpty)
                for condition in matching {
                    obligations.insert(condition.name)
                    // The last turn removes its worker. That also counts as progress. A turn with no projection of
                    // its own makes progress when the system's snapshot changes, as WF_vars in the export says.
                    let changed = try condition.changes?(machine.snapshot, turn.machine.snapshot)
                        ?? (machine.snapshot != turn.machine.snapshot)
                    #expect(changed)
                }
                machine = turn.machine
            }
            selected.append(obligations)
        }
        #expect(selected[0].isDisjoint(with: selected[1]))
    }
}

extension ProcessCopiesTests {
    @Test("Both owned and linked copies can interleave every turn")
    func graphs() throws {
        let owned = try #require(OwnedShift.Interleaving.initialMachines(copies: ["workers": 2]).first)
        let linked = try #require(LinkedShift.Interleaving.initialMachines(copies: ["workers": 2]).first)
        let ownReport = try owned.checkReport(properties: [], checkDeadlock: false, maximumStates: 100)
        let linkedReport = try linked.checkReport(properties: [], checkDeadlock: false, maximumStates: 100)
        guard case .exhausted(let own) = ownReport.outcome, case .exhausted(let peer) = linkedReport.outcome else {
            Issue.record("Expected both graphs to finish")
            return
        }
        // Each graph has two phases, before and after the first completion.
        // Each owned id cycles through absent, start and finish independently.
        #expect(own.states.count == 18)
        #expect(own.transitions.values.reduce(0) { $0 + $1.count } == 36)
        // Each linked id cycles through absent, inbox, start, finish, outbox.
        #expect(peer.states.count == 50)
        #expect(peer.transitions.values.reduce(0) { $0 + $1.count } == 100)
    }
}

extension ProcessCopiesTests {
    @Test("An actor preserves a disabled sibling's age and forgets the departed lifetime of a recycled key")
    func strongSiblingAcrossSends() async throws {
        let actor = try await ScheduledShift.Interleaving.Actor()
        let early = MemberID<ScheduledWorker>()
        let left = MemberID<ScheduledWorker>()
        let right = MemberID<ScheduledWorker>()
        try await actor.send(.hire(id: left))
        try await actor.send(.hire(id: right))
        try await actor.send(.solo(id: left))
        let first = try await actor.model
        #expect(first.reports == [true])

        // Right was disabled when left ran. An earlier key changes both physical positions.
        try await actor.send(.hire(id: early))
        try await actor.send(.race(left: left, right: right))
        let race = try await actor.model
        #expect(race.reports == [false, true])

        // Right is now older than left. A genuine departure forfeits that place.
        try await actor.send(.end(id: right))
        try await actor.send(.hire(id: right))
        try await actor.send(.race(left: left, right: right))
        let recycled = try await actor.model
        #expect(recycled.reports == [true, false])
        try await actor.send(.race(left: early, right: left))
        let continuing = try await actor.model
        #expect(continuing.reports == [true, false])
    }
}
