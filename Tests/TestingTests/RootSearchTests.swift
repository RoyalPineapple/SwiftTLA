import Dispatch
import Foundation
#if canImport(os)
import os
#else
import Synchronization
#endif
@testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

struct RootSearchTests {
    /// Hold the first source of a breadth-first level until the second finishes.
    /// The second must also see the first start, regardless of dispatch order.
    private final class ReversePair: Sendable {
        private struct Record: Sendable {
            var active: Set<Int> = []
            var peak = 0
            var finished: [Int] = []
            var invalid = false
        }

        #if canImport(os)
        private let storage = OSAllocatedUnfairLock(initialState: Record())
        #else
        private let storage = Mutex(Record())
        #endif
        private let first: Int
        private let entered = DispatchSemaphore(value: 0)
        private let completed = DispatchSemaphore(value: 0)

        init(first: Int) { self.first = first }

        func observe(_ source: Int, beginning: Bool) {
            storage.withLock { state in
                if beginning {
                    if !state.active.insert(source).inserted { state.invalid = true }
                    state.peak = max(state.peak, state.active.count)
                } else {
                    if state.active.remove(source) == nil { state.invalid = true }
                    state.finished.append(source)
                }
            }
            if beginning && source == first {
                entered.signal()
                wait(for: completed)
            } else if source == first + 1 {
                if beginning { wait(for: entered) } else { completed.signal() }
            }
        }

        func wait(for signal: DispatchSemaphore) {
            if signal.wait(timeout: .now() + 5) == .timedOut {
                storage.withLock { $0.invalid = true }
            }
        }

        func verify() {
            let record = storage.withLock { $0 }
            #expect(!record.invalid)
            #expect(record.peak == 2)
            #expect(record.active.isEmpty)
            let pair = record.finished.filter { $0 == first || $0 == first + 1 }
            #expect(pair == [first + 1, first])
        }
    }

    private typealias Store = TripleScopeStore.Machine

    private struct Edge: Hashable {
        let source: SystemSnapshot
        let action: Store.Action
        let target: SystemSnapshot
    }

    private func edges(_ graph: ReachabilityGraph<Store>, using plan: LinkedSearch) throws -> [Edge] {
        let transitions = graph.transitions
        return try graph.states.flatMap { source in
            let from = try plan.key(source)
            return try (transitions[source] ?? []).map { edge in
                Edge(source: from, action: edge.action, target: try plan.key(edge.target))
            }
        }
    }

    @Test("Reverse expansion keeps discovery order, labeled edges and the first all-win witness")
    func orderedStore() throws {
        let starts = try Store.initialMachines()
        let root = try #require(starts.first)
        let selection = try ClaimSelection<Store>(model: "TripleScopeStore", selection: [])
        let request = CheckRequest<Store>("TripleScopeStore", checking: selection.checked, deadlock: nil)
        let concrete = try LinkedSearch()
        let reduced = try request.linkedSearch(initial: starts, maximumStates: 1_000_000, workers: 1)
        try #require(reduced.reduced)
        var projectedStates: Set<SystemSnapshot> = []
        var projectedEdges: Set<Edge> = []
        for plan in [concrete, reduced] {
            // The three owned processes each have an initial send, so sources 1 and 2
            // share the first two-worker window after the single initial state.
            let pair = ReversePair(first: 1)
            let serial = try request.checkReport(initial: starts, maximumStates: 1_000_000, plan: plan, rootWorkers: 1)
            let parallel = try request.checkReport(initial: starts, maximumStates: 1_000_000, plan: plan, rootWorkers: 2,
                                                     observeRoot: { pair.observe($0, beginning: $1) })
            pair.verify()
            guard case .exhausted(let reference) = serial.outcome, case .exhausted(let graph) = parallel.outcome else {
                Issue.record("Both root searches must exhaust")
                return
            }
            #expect(graph.initialStates == reference.initialStates)
            #expect(graph.states == reference.states)
            #expect(graph.states.count == (plan.reduced ? 320 : 512))
            let ordered = try edges(graph, using: concrete)
            let expected = try edges(reference, using: concrete)
            #expect(ordered == expected)
            let keys = try Set(graph.states.map(reduced.key))
            let arcs = try Set(edges(graph, using: reduced))
            if plan.reduced {
                #expect(keys == projectedStates)
                #expect(arcs == projectedEdges)
            } else {
                #expect(ordered.count == 1_344)
                #expect(keys.count == 320 && arcs.count == 816)
                projectedStates = keys
                projectedEdges = arcs
            }
            let baseline = try SwiftTLATesting.CheckReport(model: request.name, search: serial, describedBy: root, claims: selection)
            let report = try SwiftTLATesting.CheckReport(model: request.name, search: parallel, describedBy: root, claims: selection)
            #expect(report == baseline)
            #expect(report.outcome == .held && report.claims["allWin"] == .reached)
            let witness = try #require(report.witnesses["allWin"])
            let turns = witness.steps.compactMap(\.turn)
            // Startup and three independent send, service, return, resume sequences.
            #expect(turns.count == 13)
            try request.verifyLinkedWitness(on: root, property: .allWin, turns: turns)
        }
    }

    @Test("The shortest failing delivery replays after out-of-order expansion")
    func shortestViolation() throws {
        typealias Machine = RejectSecond.Machine
        let starts = try Machine.initialMachines()
        let root = try #require(starts.first)
        let selection = try ClaimSelection<Machine>(model: "RejectSecond", selection: [])
        let request = CheckRequest<Machine>("RejectSecond", checking: selection.checked, deadlock: nil)
        let concrete = try LinkedSearch()
        let reduced = try request.linkedSearch(initial: starts, maximumStates: 1_000_000, workers: 1)
        try #require(reduced.reduced)
        for plan in [concrete, reduced] {
            // One start, one request, then the service's two distinct pending replies.
            let pair = ReversePair(first: 2)
            let serial = try request.checkReport(initial: starts, maximumStates: 1_000_000, plan: plan, rootWorkers: 1)
            let parallel = try request.checkReport(initial: starts, maximumStates: 1_000_000, plan: plan, rootWorkers: 2,
                                                     observeRoot: { pair.observe($0, beginning: $1) })
            pair.verify()
            let baseline = try SwiftTLATesting.CheckReport(model: request.name, search: serial, describedBy: root, claims: selection)
            let report = try SwiftTLATesting.CheckReport(model: request.name, search: parallel, describedBy: root, claims: selection)
            #expect(report == baseline)
            #expect(report.outcome == .violated("acceptsOnlyOne"))
            let trace = try #require(report.trace)
            try #require(trace.steps.count == 4)
            #expect(trace.steps[2].turn?.events.pending.first?.arguments == [.int(2)])
            #expect(trace.steps[3].turn?.events.delivered.first?.arguments == [.int(2)])
            let machine = try report.replay(on: Machine.self)
            let live = try machine._systemModel()
            #expect(live.answer == 2)
        }
    }

    @Test("Cancellation while a root worker is outstanding discards the window")
    func cancelledWindow() async throws {
        let starts = try Store.initialMachines()
        let request = CheckRequest<Store>("TripleScopeStore", checking: [.allWin], deadlock: nil)
        let plan = try request.linkedSearch(initial: starts, maximumStates: 1_000_000, workers: 1)
        try #require(plan.reduced)
        let pair = ReversePair(first: 1)
        let ready = DispatchSemaphore(value: 0)
        let cancelled = DispatchSemaphore(value: 0)
        let task = Task.detached {
            defer { ready.signal() }
            _ = try request.checkReport(initial: starts, maximumStates: 1_000_000, plan: plan, rootWorkers: 2,
                                        observeRoot: { source, beginning in
                pair.observe(source, beginning: beginning)
                if source == 1 && beginning {
                    ready.signal()
                    pair.wait(for: cancelled)
                }
            })
        }
        // Avoid depending on the cooperative task pool while the worker is held.
        Thread.detachNewThread {
            ready.wait()
            task.cancel()
            cancelled.signal()
        }
        do {
            try await task.value
            Issue.record("Cancelled root search returned a report")
        } catch is CancellationError {
            pair.verify()
        }
    }
}
