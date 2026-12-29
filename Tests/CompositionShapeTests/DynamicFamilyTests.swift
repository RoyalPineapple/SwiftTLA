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
