@testable import CheckFixtures
import Dispatch
import Foundation
#if canImport(os)
import os
#else
import Synchronization
#endif
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

struct LinkedPreparationTests {
    private enum Phase: Hashable, Sendable {
        case discovery, partition
    }

    private struct Job: Hashable, Sendable {
        let phase: Phase
        let path: String
    }

    /// The observer runs on the preparation workers. Holding one job open until
    /// another job ends makes overlap observable without depending on wall time.
    /// A finite deadline makes serialization or starvation a test failure.
    private final class Probe: Sendable {
        struct Record: Sendable {
            var active: Set<Job> = []
            var began: [Job] = []
            var ended: [Job] = []
            var peak = 0
            var invalid = false
            var timedOut = false
        }

        #if canImport(os)
        private let storage = OSAllocatedUnfairLock(initialState: Record())
        #else
        private let storage = Mutex(Record())
        #endif
        private let held: Job?
        private let release: Job?

        init(held: Job? = nil, release: Job? = nil) {
            self.held = held
            self.release = release
        }

        var record: Record { storage.withLock { $0 } }

        func observe(_ event: LinkedPreparation.Event) {
            let job: Job
            let beginning: Bool
            switch event {
            case .discovery(let path, let begin):
                job = Job(phase: .discovery, path: path)
                beginning = begin
            case .partition(let path, let begin):
                job = Job(phase: .partition, path: path)
                beginning = begin
            }
            storage.withLock { state in
                if beginning {
                    if !state.active.insert(job).inserted { state.invalid = true }
                    state.began.append(job)
                    state.peak = max(state.peak, state.active.count)
                } else {
                    if state.active.remove(job) == nil { state.invalid = true }
                    state.ended.append(job)
                }
            }
            guard beginning, let held, let release, job == held || job == release else { return }
            // Even when the released worker wins the race to start, it must
            // observe its sibling before finishing. Both orders exercise overlap.
            let deadline = Date().addingTimeInterval(5)
            while !storage.withLock({ job == held ? $0.ended.contains(release) : $0.began.contains(held) }) {
                if Date() >= deadline {
                    storage.withLock { $0.timedOut = true }
                    return
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
    }

    private struct Arc<Action: Hashable>: Hashable {
        let source: SystemSnapshot
        let action: Action
        let target: SystemSnapshot
    }

    private struct LabeledArc<Action: Hashable>: Hashable {
        let arc: Arc<Action>
        let events: RecordedTurn.Events
        let outputs: [TransitionEffectObservation]

        // Events are Equatable. The equality generated from every field also
        // distinguishes different ordered message batches to the same target.
        func hash(into hasher: inout Hasher) {
            hasher.combine(arc)
        }
    }

    private struct Evidence<Action: Hashable>: Equatable {
        let starts: Set<SystemSnapshot>
        let states: Set<SystemSnapshot>
        let arcs: Set<LabeledArc<Action>>
        let claims: [String: SwiftTLATesting.CheckReport.ClaimResult]
        let witnesses: [String: SwiftTLATesting.CheckReport.Trace]
    }

    private func evidence<Spec: SystemSpecification>(
        _ request: CheckRequest<SystemMachine<Spec>>, selection: ClaimSelection<SystemMachine<Spec>>,
        starts: [SystemMachine<Spec>], plan: LinkedSearch
    ) throws -> Evidence<Spec.Action> {
        typealias Machine = SystemMachine<Spec>
        let root = try #require(starts.first)
        let search = try TurnReceipt.recording {
            try request.checkReport(initial: starts, maximumStates: 2_000, plan: plan)
        }
        guard case .exhausted(let graph) = search.outcome else {
            Issue.record("The preparation comparison's root search did not exhaust")
            throw LinkedPlanError.incomplete
        }
        let report = try SwiftTLATesting.CheckReport(model: request.name, search: search, describedBy: root, claims: selection)
        #expect(report.outcome == .held)
        var arcs: Set<LabeledArc<Spec.Action>> = []
        var recorded: Set<Arc<Spec.Action>> = []
        for (source, edges) in graph.transitions {
            let from = try plan.key(source)
            for edge in edges {
                recorded.insert(.init(source: from, action: edge.action, target: try plan.key(edge.target)))
            }
            let machine = Machine(snapshot: source)
            for step in try machine.observedTurns() {
                let target = try plan.key(step.machine.snapshot)
                let turn = try step.machine._recordedTurn(step.action, from: source, to: step.machine.snapshot,
                    receipt: step.receipt)
                let observed = try #require(turn)
                arcs.insert(.init(arc: .init(source: from, action: step.action, target: target),
                                  events: observed.events, outputs: step.outputs))
            }
        }
        #expect(Set(arcs.map(\.arc)) == recorded)
        for (name, witness) in report.witnesses {
            let property = try #require(selection.checked.first { ClaimSelection<Machine>.name($0) == name })
            try request.verifyLinkedWitness(initial: starts, property: property, turns: witness.steps.compactMap(\.turn))
        }
        let initialKeys = try Set(graph.initialStates.map(plan.key))
        let keys = try Set(graph.states.map(plan.key))
        return .init(starts: initialKeys, states: keys, arcs: arcs, claims: report.claims, witnesses: report.witnesses)
    }

    private func check(_ probe: Probe, expected: Set<Job>, budget: Int, overlap: Bool,
                       finishingFirst: Job? = nil, finishingSecond: Job? = nil) throws {
        let record = probe.record
        #expect(!record.invalid && !record.timedOut)
        #expect(record.active.isEmpty)
        #expect(Set(record.began) == expected && Set(record.ended) == expected)
        #expect(record.began.count == expected.count && record.ended.count == expected.count)
        #expect(record.peak <= budget)
        if overlap { #expect(record.peak >= 2) }
        if let finishingFirst, let finishingSecond {
            let first = try #require(record.ended.firstIndex(of: finishingFirst))
            let second = try #require(record.ended.firstIndex(of: finishingSecond))
            #expect(first < second)
        }
    }

    private func compareWarm(_ plan: LinkedSearch, to cold: LinkedSearch) {
        #expect(plan.analyses == 0 && plan.discoveryStates == 0)
        #expect(plan.roles.map(\.name) == cold.roles.map(\.name))
        #expect(plan.roles.map(\.operations) == cold.roles.map(\.operations))
        #expect(plan.roles.map(\.states) == cold.roles.map(\.states))
        #expect(plan.roles.map(\.edges) == cold.roles.map(\.edges))
        #expect(plan.roles.map(\.classes) == cold.roles.map(\.classes))
        #expect(plan.roles.map(\.fallback) == cold.roles.map(\.fallback))
        let cached = plan.roles.compactMap(\.reduction)
        let built = cold.roles.compactMap(\.reduction)
        #expect(cached.count == plan.roles.count)
        #expect(cached.compactMap(\.handle) == built.compactMap(\.handle))
        #expect(cached.compactMap(\.behavior) == built.compactMap(\.behavior))
        #expect(cached.allSatisfy { $0.loaded && !$0.built && !$0.partitioned })
    }

    private func compareWorkers<Spec: SystemSpecification>(
        _: SystemMachine<Spec>.Type, name: String, starts: [SystemMachine<Spec>],
        expected: Set<Job>, first: Job?, second: Job?
    ) throws -> Evidence<Spec.Action> {
        typealias Machine = SystemMachine<Spec>
        let selection = try ClaimSelection<Machine>(model: name, selection: [])
        let request = CheckRequest<Machine>(name, checking: selection.checked, deadlock: nil, starts: { _ in starts })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        let serialStorage = ReductionStorage(root: directory.appendingPathComponent("serial"))
        let serialProbe = Probe()
        let serial = try request.linkedSearch(initial: starts, maximumStates: 1_000_000, storage: serialStorage,
                                               workers: 1, observe: { serialProbe.observe($0) })
        try check(serialProbe, expected: expected, budget: 1, overlap: false)
        let reference = try evidence(request, selection: selection, starts: starts, plan: serial)
        for workers in [2, 4, 8] {
            // Require one sibling to finish ahead of the other, then reverse
            // the imposed order on the next run. Reports must remain identical.
            let held = workers == 4 ? second : first
            let release = workers == 4 ? first : second
            let probe = Probe(held: held, release: release)
            let storage = ReductionStorage(root: directory.appendingPathComponent("workers-\(workers)"))
            let cold = try request.linkedSearch(initial: starts, maximumStates: 1_000_000, storage: storage,
                                                 workers: workers, observe: { probe.observe($0) })
            try check(probe, expected: expected, budget: workers, overlap: held != nil,
                      finishingFirst: release, finishingSecond: held)
            #expect(cold.roles == serial.roles)
            #expect(cold.analyses == serial.analyses && cold.discoveryStates == serial.discoveryStates)
            let observed = try evidence(request, selection: selection, starts: starts, plan: cold)
            #expect(observed == reference)

            let warmProbe = Probe()
            let warm = try request.linkedSearch(initial: starts, maximumStates: 1_000_000, storage: storage,
                                                 workers: workers, observe: { warmProbe.observe($0) })
            try check(warmProbe, expected: [], budget: workers, overlap: false)
            compareWarm(warm, to: cold)
            let reused = try evidence(request, selection: selection, starts: starts, plan: warm)
            #expect(reused == reference)
        }
        return reference
    }

    @Test("Independent configured discoveries overlap under one worker budget and preserve both reply histories")
    func independentDiscoveries() throws {
        typealias Machine = DistinctInventoryAnalysisStore.Interleaving
        let starts = try Machine.initialMachines(configuration: .init(rightDebugChangesReserve: true))
        let left = Job(phase: .discovery, path: "leftStock")
        let right = Job(phase: .discovery, path: "rightStock")
        let expected: Set<Job> = [left, right, .init(phase: .partition, path: "leftStock"), .init(phase: .partition, path: "rightStock")]
        let reference = try compareWorkers(Machine.self, name: "DistinctInventoryAnalysisStore", starts: starts,
                                           expected: expected, first: left, second: right)
        #expect(reference.claims["leftNeverWinsTwice"] == .held)
        #expect(reference.claims["bothDone"] == .reached)
        #expect(reference.claims["rightWinsTwice"] == .reached)
    }

    @Test("A single union discovery prepares two distinct scope partitions concurrently")
    func independentPartitions() throws {
        typealias Machine = TripleScopeStore.Interleaving
        let starts = try Machine.initialMachines()
        let reserve = Job(phase: .partition, path: "firstStock")
        let remove = Job(phase: .partition, path: "damagedStock")
        let expected: Set<Job> = [.init(phase: .discovery, path: "firstStock"), reserve, remove]
        let reference = try compareWorkers(Machine.self, name: "TripleScopeStore", starts: starts,
                                           expected: expected, first: reserve, second: remove)
        #expect(reference.claims["allWin"] == .reached)
    }

    @Test("Two aliases of one faulty service require one discovery and retain the double-grant witness")
    func sharedFaultyService() throws {
        typealias Machine = ObservableInventoryStore.Interleaving
        let starts = try Machine.initialMachines()
        let expected: Set<Job> = [.init(phase: .discovery, path: "inventory"), .init(phase: .partition, path: "inventory")]
        let reference = try compareWorkers(Machine.self, name: "ObservableInventoryStore", starts: starts,
                                           expected: expected, first: nil, second: nil)
        #expect(reference.claims["bothWin"] == .reached)
        let witness = try #require(reference.witnesses["bothWin"])
        let messages = witness.steps.compactMap(\.turn).flatMap(\.events.delivered)
        #expect(messages.filter { $0.receiver == "inventory" }.map(\.effect) == ["remove", "reserve"])
        let replies = messages.filter { $0.sender == "inventory" }
        #expect(replies.map(\.receiver) == ["warehouse", "checkout"])
        #expect(replies.map(\.arguments) == [[.bool(true)], [.bool(true)]])
    }

    @Test("The default preparation budget overlaps independent discoveries",
          .enabled(if: ProcessInfo.processInfo.activeProcessorCount >= 3))
    func defaultWorkersOverlap() throws {
        typealias Machine = DistinctInventoryAnalysisStore.Interleaving
        let starts = try Machine.initialMachines(configuration: .init(rightDebugChangesReserve: true))
        let selection = try ClaimSelection<Machine>(model: "DistinctInventoryAnalysisStore", selection: [])
        let request = CheckRequest<Machine>("DistinctInventoryAnalysisStore", checking: selection.checked, deadlock: nil, starts: { _ in starts })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let left = Job(phase: .discovery, path: "leftStock")
        let right = Job(phase: .discovery, path: "rightStock")
        let probe = Probe(held: left, release: right)
        let plan = try request.linkedSearch(initial: starts, maximumStates: 1_000_000,
                                            storage: ReductionStorage(root: directory), observe: { probe.observe($0) })
        let expected: Set<Job> = [left, right, .init(phase: .partition, path: "leftStock"), .init(phase: .partition, path: "rightStock")]
        try check(probe, expected: expected, budget: LinkedPreparation.defaultWorkers, overlap: true,
                  finishingFirst: right, finishingSecond: left)
        #expect(plan.analyses == 2 && plan.discoveryStates == 6)
        #expect(plan.roles.map(\.classes) == [2, 2])
    }

    /// Wait for both events off the cooperative pool so busy tests cannot
    /// postpone cancellation until the held worker has timed out.
    private final class CancellationGate: Sendable {
        private struct State: Sendable {
            var finished = false
            var cancelledAtJoin = false
            var timedOut = false
        }

        private let entered = DispatchSemaphore(value: 0)
        private let siblingFinished = DispatchSemaphore(value: 0)
        private let release = DispatchSemaphore(value: 0)
        #if canImport(os)
        private let storage = OSAllocatedUnfairLock(initialState: State())
        #else
        private let storage = Mutex(State())
        #endif
        private let held: Job
        private let sibling: Job

        init(held: Job, sibling: Job) {
            self.held = held
            self.sibling = sibling
        }

        var cancelledAtJoin: Bool { storage.withLock { $0.cancelledAtJoin && !$0.timedOut } }

        func finished() {
            storage.withLock { $0.finished = true }
            entered.signal()
        }

        func coordinate(cancel: () -> Void) {
            // Setup and, for partition jobs, the whole discovery precede this
            // event. An early return must also wake the coordinator.
            entered.wait()
            guard !storage.withLock({ $0.finished }) else { return }
            let ready = siblingFinished.wait(timeout: .now() + 5) == .success
            cancel()
            storage.withLock { $0.cancelledAtJoin = ready }
            release.signal()
        }

        func observe(_ event: LinkedPreparation.Event) {
            let job: Job
            let beginning: Bool
            switch event {
            case .discovery(let path, let begin):
                job = Job(phase: .discovery, path: path)
                beginning = begin
            case .partition(let path, let begin):
                job = Job(phase: .partition, path: path)
                beginning = begin
            }
            if !beginning && job == sibling {
                siblingFinished.signal()
            }
            guard beginning && job == held else { return }
            entered.signal()
            if release.wait(timeout: .now() + 10) == .timedOut {
                storage.withLock { $0.timedOut = true }
            }
        }
    }

    private func cancelPreparation<Spec: SystemSpecification>(
        _: SystemMachine<Spec>.Type, name: String, starts: [SystemMachine<Spec>],
        held: Job, sibling: Job
    ) async throws {
        typealias Machine = SystemMachine<Spec>
        let selection = try ClaimSelection<Machine>(model: name, selection: [])
        let request = CheckRequest<Machine>(name, checking: selection.checked, deadlock: nil, starts: { _ in starts })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ReductionStorage(root: directory)
        let gate = CancellationGate(held: held, sibling: sibling)
        let task = Task.detached {
            defer { gate.finished() }
            return try request.linkedSearch(initial: starts, maximumStates: 1_000_000, storage: storage,
                                            workers: 2, observe: { gate.observe($0) })
        }
        Thread.detachNewThread { gate.coordinate { task.cancel() } }
        do {
            _ = try await task.value
            Issue.record("Cancelled preparation returned a result")
        } catch is CancellationError {
            // Expected from the ordinary preparation entry point.
        }
        #expect(gate.cancelledAtJoin)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(!files.contains { $0.hasSuffix(".reduction") || $0.hasSuffix(".partial") })

        // The same scope must build cold after the cancelled wave. Neither
        // completed siblings nor partially validated partitions were published.
        let retry = try request.linkedSearch(initial: starts, maximumStates: 1_000_000, storage: storage, workers: 2)
        let summaries = retry.roles.compactMap(\.reduction)
        try #require(summaries.count == retry.roles.count && !summaries.isEmpty)
        #expect(summaries.allSatisfy { !$0.loaded && $0.handle != nil })
        #expect(retry.analyses > 0 && retry.discoveryStates > 0)
    }

    /// Counts the jobs a preparation started.
    private final class Started: Sendable {
        #if canImport(os)
        private let count = OSAllocatedUnfairLock(initialState: 0)
        #else
        private let count = Mutex(0)
        #endif

        func add() { count.withLock { $0 += 1 } }
        var value: Int { count.withLock { $0 } }
    }

    @Test("Cancelling the caller stops every lane from starting another job")
    func lanesStopOnCancellation() async throws {
        let started = Started()
        let release = DispatchSemaphore(value: 0)
        let team = LinkedPreparation(workers: 3)
        let task = Task.detached {
            try team.map(Array(0..<400)) { input in
                started.add()
                // The first job holds the preparation open until the caller is cancelled, so it cannot finish first
                // however slowly this machine runs.
                if input == 0 {
                    release.wait()
                } else {
                    Thread.sleep(forTimeInterval: 0.005)
                }
            }
        }
        while started.value < 4 { try await Task.sleep(for: .milliseconds(1)) }
        task.cancel()
        // The lanes ask the caller's task itself, so nothing here waits for anyone to notice the cancellation.
        let atCancellation = started.value
        release.signal()
        do {
            _ = try await task.value
            Issue.record("A cancelled preparation returned its results")
        } catch is CancellationError {}
        // Each lane may start the job it was taking when the caller was cancelled, and no other.
        #expect(started.value - atCancellation <= 3, "\(started.value - atCancellation) jobs started after cancellation")
    }

    @Test("Concurrent starts bind each caller to its service and its own copy bound")
    func lanesBindTheirOwnMembers() throws {
        let widths = (0..<16).map { $0 % 4 }
        let seen = try LinkedPreparation(workers: 4).map(widths) { width in
            let starts = try RetiredCallerStore.Interleaving.initialMachines(copies: ["buyers": width])
            let owner = try #require(starts.first)
            #expect(owner.copyBounds == ["buyers": width])
            #expect(throws: SystemMachineError.unresolvedLink("Checkout")) {
                try Checkout.Interleaving.initialMachines()
            }
            return try owner.successors().count
        }
        #expect(seen == widths)
    }

    @Test("Cancellation before a discovery or partition join publishes no partial wave",
          arguments: [false, true])
    func cancelledPreparation(duringPartition: Bool) async throws {
        if duringPartition {
            let starts = try TripleScopeStore.Interleaving.initialMachines()
            try await cancelPreparation(TripleScopeStore.Interleaving.self, name: "TripleScopeStore", starts: starts,
                                        held: .init(phase: .partition, path: "firstStock"),
                                        sibling: .init(phase: .partition, path: "damagedStock"))
        } else {
            let starts = try DistinctInventoryAnalysisStore.Interleaving.initialMachines(configuration: .init(rightDebugChangesReserve: true))
            try await cancelPreparation(DistinctInventoryAnalysisStore.Interleaving.self, name: "DistinctInventoryAnalysisStore", starts: starts,
                                        held: .init(phase: .discovery, path: "leftStock"),
                                        sibling: .init(phase: .discovery, path: "rightStock"))
        }
    }

}

extension LinkedPreparationTests {
    @Test("An absent copied receiver starts no proof. Both addresses use the first live binding")
    func firstLiveCopy() throws {
        let start = try #require(try AddressedStock.Interleaving.initialMachines(copies: ["stock": 2]).first)
        var plan = try LinkedSearch(start.topology([start.snapshot], selection: [], prefix: ""))
        var began = 0, finished = 0
        func observe(_ event: LinkedSearch.Discovery) {
            switch event {
            case .began: began += 1
            case .finished: finished += 1
            }
        }
        let empty = try plan.key(start.snapshot, limit: defaultCheckStateLimit, report: observe)
        #expect(empty == start.snapshot)
        #expect(!plan.reduced && plan.discoveryStates == 0)
        #expect(began == 0 && finished == 0)
        let rows = try start.successors()
        #expect(rows.count == 2)
        for step in rows {
            _ = try plan.key(step.machine.snapshot, limit: defaultCheckStateLimit, report: observe)
            #expect(plan.roles.map(\.classes) == [2])
            #expect(plan.reduced)
            #expect(began == 1 && finished == 1)
        }
    }
}
