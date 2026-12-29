@_spi(Checking) @testable import SwiftTLA
import Testing

struct DynamicFamilyTests {
    private typealias Worker = DynamicFamilyWorker
    private typealias Desk = DynamicFamilyDesk

    @Test func aNewCopyStartsBothBindingsAndAnUnrelatedInputPreservesTheirCounters() throws {
        let starts = try Desk.Interleaving.initialMachines(copies: ["workers": 2])
        let empty = try #require(starts.first)
        let id = MemberID<Worker>(number: 2)
        var hired = empty
        try hired.step(.hire(id: id))
        let worker = try #require(try hired._liveState.workers[id])
        #expect(worker.position[false] == .record)
        #expect(worker.position[true] == .record)
        let initial = try hired.successors()
        #expect(initial.map(\.action) == [
            ._inside_workers(id, .record(process: false)),
            ._inside_workers(id, .record(process: true))
        ])

        for first in [false, true] {
            var desk = hired
            try desk.step(._inside_workers(id, .record(process: first)))
            // The other binding waits, so the parent may accept an input.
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
        let starts = try Desk.Interleaving.initialMachines(copies: ["workers": 1])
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
        typealias Family = DynamicLinkedFamily.Interleaving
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
