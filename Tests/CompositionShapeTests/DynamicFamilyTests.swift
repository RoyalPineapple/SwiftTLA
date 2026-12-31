@_spi(Checking) @testable import SwiftTLA
import Testing

struct DynamicFamilyTests {
    private typealias Worker = DynamicFamilyWorker
    private typealias Desk = DynamicFamilyDesk

    @Test func aNewCopyStartsBothBindingsAndAnUnrelatedInputPreservesTheirCounters() throws {
        let starts = try _CheckedSubject<Desk>.initialMachines(copies: ["workers": 2])
        let empty = try #require(starts.first)
        let id = MemberID<Worker>(number: 2)
        var hired = empty
        try hired.step(.hire(id: id))
        let worker = try #require(try hired._liveState.workers[id])
        #expect(worker.position[false] == .record)
        #expect(worker.position[true] == .record)
        let initial = try hired.successors()
        #expect(initial.map(\.action) == [
            .hire(id: MemberID<Worker>(number: 1)), .resume(id: id), .open,
            ._inside_workers(id, .record(process: false)),
            ._inside_workers(id, .record(process: true))
        ])

        var opened = hired
        try opened.step(.open)
        let beforeRecord = try opened._liveState
        #expect(beforeRecord.opened)
        let untouched = try #require(beforeRecord.workers[id])
        #expect(untouched.order.isEmpty)
        #expect(untouched.position == [false: .record, true: .record])

        for first in [false, true] {
            var desk = hired
            try desk.step(._inside_workers(id, .record(process: first)))
            try desk.step(.open)
            let paused = try desk._liveState
            let waiting = try #require(paused.workers[id])
            #expect(paused.opened)
            #expect(waiting.order == [first])
            #expect(waiting.position[first] == .finished)
            #expect(waiting.position[!first] == .record)
            try desk.step(.resume(id: id))
            try desk.step(._inside_workers(id, .record(process: !first)))
            let done = try #require(try desk._liveState.workers[id])
            #expect(done.order == [first, !first])
            #expect(done.position[false] == .finished && done.position[true] == .finished)
            #expect(try desk.isIdle)
        }
    }

    @Test func sendingTheHireRunsOneBindingAndResumingRunsOnlyTheOther() throws {
        let starts = try _CheckedSubject<Desk>.initialMachines(copies: ["workers": 1])
        var desk = try #require(starts.first)
        let id = MemberID<Worker>(number: 1)
        _ = try desk.send(.hire(id: id))
        let order = try #require(try desk._liveState.workers[id]?.order)
        try #require(order.count == 1)
        _ = try desk.send(.open)
        #expect(try desk._liveState.workers[id]?.order == order)
        _ = try desk.send(.resume(id: id))
        #expect(try desk._liveState.workers[id]?.order == [order[0], !order[0]])
        #expect(try desk.isIdle)
    }
}

extension DynamicFamilyTests {
    @Test(arguments: [false, true])
    func linkedFamilyStartsOnlyOnInsertion(first: Bool) throws {
        typealias Family = _CheckedSubject<DynamicLinkedFamily>
        let starts = try Family.initialMachines(copies: ["workers": 2])
        let id = MemberID<Worker>(number: 2)
        var desk = try #require(starts.first)
        try desk.step(.hire(id: id))
        let hired = try #require(try desk._liveState.$workers[id]?.member)
        #expect(hired.position == [false: .record, true: .record])
        try desk.step(._inside_workers(id, .record(process: first)))
        let paused = try #require(try desk._liveState.$workers[id]?.member)
        #expect(paused.position == [first: .finished, !first: .record])
        #expect(paused.order == [first])

        var replacement = desk
        try replacement.step(.remove(id: id))
        try replacement.step(.hire(id: id))
        #expect(try replacement._liveState.$workers[id]?.member == hired)

        // Resume enqueues a message and tries to insert under the same live ID.
        try desk.step(.resume(id: id))
        let restored = try desk._systemStored(desk._systemModelForStep())
        #expect(restored.snapshot == desk.snapshot)
        #expect(try restored._liveState.$workers[id]?.member == paused)
        desk = restored
        try desk.step(.deliver_self__send_workers(id))
        try desk.step(._inside_workers(id, .record(process: !first)))
        let done = try #require(try desk._liveState.$workers[id]?.member)
        #expect(done.order == [first, !first])
        #expect(done.position == [false: .finished, true: .finished])
    }
}

extension DynamicFamilyTests {
    @Test func actorRunsOneBindingThenDeliversToTheSameCopy() async throws {
        typealias Family = _CheckedSubject<DynamicLinkedFamily>
        let starts = try Family.initialMachines(copies: ["workers": 1])
        let start = try #require(starts.first)
        let graph = try ReachabilityGraph(initialMachines: starts, maximumStates: 18,
            checking: ModelChecks(properties: Set(Family.Property.allCases), checkDeadlock: true))
        #expect(graph.stateCount == 17 && graph.edgeCount == 45)
        let id = MemberID<DynamicFamilyWorker>(number: 1)
        let log = StepLog<Family>()
        let actor = try await MachineActor(machine: start, using: SeededRandom(seed: 55),
            observing: { log.append($0) }, handler: nil)
        try await actor.send(.hire(id: id))
        try await actor.settle()
        let paused = try await actor.model
        let worker = try #require(paused.$workers[id]?.member)
        try #require(worker.order.count == 1)
        let first = worker.order[0]
        #expect(worker.position == [first: .finished, !first: .record])
        try await actor.send(.resume(id: id))
        try await actor.settle()
        let done = try await actor.model
        #expect(done.$workers[id]?.member.order == [first, !first])
        let steps = log.all
        #expect(steps.map(\.input) == [.hire(id: id), nil, .resume(id: id), nil, nil])
        #expect(CheckedGraph(graph).refuses(steps, from: start.snapshot, requireTerminal: false) == nil)
    }
}
