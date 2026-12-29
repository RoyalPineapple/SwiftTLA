@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLATesting
import Testing

struct RootShortestStopTests {
    private typealias Machine = ShortestStopOwner.Interleaving

    @Test("An unfinished sibling stops one turn before the first source can violate the invariant")
    func shorterStop() throws {
        let starts = try Machine.initialMachines()
        try #require(starts.count == 1)
        let root = starts[0]
        let choices = try root.successors()
        let phases = try choices.map { try $0.machine._systemModel().job.phase }
        try #require(phases == [1, 2])

        let selection = try ClaimSelection<Machine>(model: "ShortestStopOwner", selection: ["neverFinished"])
        let request = CheckRequest<Machine>("ShortestStopOwner", checking: selection.checked, deadlock: .satisfied)
        let search = try TurnReceipt.recording(for: Machine.self) {
            try request.checkReport(initial: starts, maximumStates: 100)
        }
        guard case .counterexample(let witness) = search.outcome else {
            Issue.record("Expected a stopped process")
            return
        }
        try #require(witness.violations == [.deadlock])
        try #require(witness.trace.count == 2)
        #expect(witness.trace[1].state == choices[1].machine.snapshot)
        #expect(search.deadlockResult?.observed == .violated)
        // This job begins with exactly one #oneOf. If rendering executes even
        // the first attempt again, the selected script will no longer be waiting.
        let receipt = try #require(witness.turnReceipts[1])
        let script = try #require(receipt.choice)
        #expect(script.taken == [1])
        let probe = ChoiceScript(expectedSizes: script.sizes, expectedValues: script.values, expectedSite: script.inside)
        probe.start(script.taken)
        let report = try ChoiceScript.$selected.withValue(probe) {
            try SwiftTLATesting.CheckReport(model: request.name, search: search, describedBy: root, claims: selection)
        }
        let untouched = probe.run.withLock { $0.attempt == .waiting && $0.taken.isEmpty }
        #expect(untouched)
        #expect(report.outcome == .stopped)
        let steps = try #require(report.trace).steps
        try #require(steps.count == 2)
        let turn = try #require(steps[1].turn)

        // The recorded turn is the second choice's turn, and that choice leaves the process stopped.
        let stopped = choices[1].machine
        let observed = try stopped._recordedTurn(choices[1].action, from: root.snapshot,
                                                  to: stopped.snapshot, receipt: receipt)
        #expect(observed == turn)
        #expect(turn.choice == script)
        #expect(try stopped._recordedTurn(choices[1].action, from: root.snapshot, to: stopped.snapshot) == nil)
        let unfinished = try stopped._hasUnfinishedProcess
        let moves = try stopped.successors()
        let isStopped = try stopped._isStopped(hasSuccessor: !moves.isEmpty)
        #expect(unfinished && moves.isEmpty && isStopped)

        // With stopping unselected, the first source's next turn really does fail.
        let safety = CheckRequest<Machine>("ShortestStopOwner", checking: selection.checked, deadlock: nil)
        let longer = try TurnReceipt.recording(for: Machine.self) {
            try safety.checkReport(initial: starts, maximumStates: 100)
        }
        let violation = try SwiftTLATesting.CheckReport(model: safety.name, search: longer, describedBy: root, claims: selection)
        #expect(violation.outcome == .violated("neverFinished"))
        #expect(violation.trace?.steps.count == 3)
        guard case .counterexample(let longerWitness) = longer.outcome else {
            Issue.record("Expected the invariant to fail")
            return
        }
        var finished = root
        for step in longerWitness.trace.dropFirst() {
            finished = try #require(finished.successors().first { $0.machine.snapshot == step.state }?.machine)
        }
        let model = try finished._systemModel()
        let stillRunning = try finished._hasUnfinishedProcess
        let remaining = try finished.successors()
        let finishedStopped = try finished._isStopped(hasSuccessor: !remaining.isEmpty)
        #expect(model.job.phase == 3)
        #expect(!stillRunning && remaining.isEmpty && !finishedStopped)
    }

    @Test("When the stop wins, the summary reports no invariant that its trace does not show")
    func supersededInvariant() throws {
        let starts = try Machine.initialMachines()
        let selection = try ClaimSelection<Machine>(model: "ShortestStopOwner", selection: ["neverFinished"])
        let summary = try CheckerRun.run(initialMachines: starts, maximumStates: 100,
            checking: .init(properties: selection.checked, checkDeadlock: true), stopOnViolation: true) { _ in }
        #expect(summary.completion == .decisiveViolation)
        #expect(summary.deadlockFound)
        #expect(summary.violatedInvariants.isEmpty)
    }

    @Test("When the stop wins, no observer hears of the edge failure it replaces")
    func supersededInvariantIsNotEmitted() throws {
        let starts = try Machine.initialMachines()
        let selection = try ClaimSelection<Machine>(model: "ShortestStopOwner", selection: ["neverFinished"])
        var failures = 0, stops = 0
        _ = try CheckerRun.run(initialMachines: starts, maximumStates: 100,
            checking: .init(properties: selection.checked, checkDeadlock: true), stopOnViolation: true) { event in
            switch event {
            case .invariantFailure: failures += 1
            case .deadlock: stops += 1
            default: break
            }
        }
        #expect(failures == 0)
        #expect(stops == 1)
    }

    @Test("A model reports the same stop and trace with linked classes and with concrete states")
    func reducedAndConcreteAgree() async throws {
        var reduced: SwiftTLATesting.CheckReport?
        var concrete: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            reduced = try await #check(ReducedShortestStopOwner.self)
        } matching: { $0.comments.contains { $0.rawValue.hasPrefix("ReducedShortestStopOwner stopped:") } }
        try await withKnownIssue {
            concrete = try await #check(ReducedShortestStopOwner.self, maximumStates: 1_000)
        } matching: { $0.comments.contains { $0.rawValue.hasPrefix("ReducedShortestStopOwner stopped:") } }
        let classes = try #require(reduced)
        let states = try #require(concrete)
        let chime = try #require(classes.linkedRoles?.first { $0.name == "chime" })
        #expect(chime.fallback == nil && chime.classes < chime.states, "\(chime)")
        #expect(classes.exploredKeys != nil && states.exploredKeys == nil)
        #expect(classes.outcome == .stopped && states.outcome == .stopped)
        #expect(classes.trace == states.trace)
        #expect(classes.trace?.steps.count == 2)
    }

    @Test("When the stop wins, its trace's evidence has no temporal finding or branch of the arrival it replaces")
    func supersededArrivalLeavesNoEvidence() throws {
        typealias Temporal = TemporalShortestStopOwner.Interleaving
        let starts = try Temporal.initialMachines()
        let selection = try ClaimSelection<Temporal>(model: "TemporalShortestStopOwner",
                                                     selection: ["neverFive", "neverFour"])
        func run(deadlock: Bool) throws -> (MachineValidationSummary<Temporal.Property>, events: [String]) {
            var events: [String] = []
            let summary = try CheckerRun.run(initialMachines: starts, maximumStates: 100,
                checking: ModelChecks(properties: selection.checked, checkDeadlock: deadlock).retainingGraph,
                stopOnViolation: true) { event in
                switch event {
                case .temporalSafetyProbeFailure: events.append("probe")
                case .invariantFailure: events.append("invariant")
                case .deadlock: events.append("deadlock")
                case .state(let id, _, _, let predecessor, _): events.append("state \(id) from \(predecessor ?? -1)")
                default: break
                }
            }
            return (summary, events)
        }
        // Without deadlock checking nothing is held, and the replaced source's arrivals report both findings.
        let plain = try run(deadlock: false)
        #expect(plain.events.filter { $0 == "probe" || $0 == "invariant" } == ["probe", "invariant"], "\(plain.events)")
        let (summary, events) = try run(deadlock: true)
        #expect(summary.deadlockFound && summary.violatedInvariants.isEmpty)
        #expect(events.filter { !$0.hasPrefix("state") } == ["deadlock"], "\(events)")
        #expect(summary.branchEvidence?.decisiveArrival == nil)
    }

    @Test("Without a shorter stop, the held edge failure is reported as it is without deadlock checking")
    func unstoppedSiblingReleasesTheFailure() throws {
        typealias Unstopped = UnstoppedOwner.Interleaving
        let starts = try Unstopped.initialMachines()
        let selection = try ClaimSelection<Unstopped>(model: "UnstoppedOwner", selection: ["neverFive"])
        func run(deadlock: Bool) throws -> (MachineValidationSummary<Unstopped.Property>, failures: Int, stops: Int) {
            var failures = 0, stops = 0
            let summary = try CheckerRun.run(initialMachines: starts, maximumStates: 100,
                checking: .init(properties: selection.checked, checkDeadlock: deadlock), stopOnViolation: true) { event in
                switch event {
                case .invariantFailure: failures += 1
                case .deadlock: stops += 1
                default: break
                }
            }
            return (summary, failures, stops)
        }
        let held = try run(deadlock: true)
        let plain = try run(deadlock: false)
        #expect(held.0.completion == .decisiveViolation && !held.0.deadlockFound)
        #expect(held.0.violatedInvariants == plain.0.violatedInvariants && !held.0.violatedInvariants.isEmpty)
        #expect(held.failures == 1 && plain.failures == 1 && held.stops == 0)
    }

    @Test("A check cancelled while it looks for a shorter stop still reports the failure it held")
    func cancelledScanReleasesTheFailure() async throws {
        typealias Unstopped = UnstoppedOwner.Interleaving
        let starts = try Unstopped.initialMachines()
        let selection = try ClaimSelection<Unstopped>(model: "UnstoppedOwner", selection: ["neverFive"])
        // The arrival at phase 4 is the first successor of the source whose next successor fails.
        let task = Task.detached { () throws -> (failures: Int, cancelledAt: Int?) in
            var failures = 0
            var cancelledAt: Int?
            do {
                _ = try CheckerRun.run(initialMachines: starts, maximumStates: 100,
                    checking: .init(properties: selection.checked, checkDeadlock: true), stopOnViolation: true) { event in
                    switch event {
                    case .invariantFailure: failures += 1
                    case .state(let id, _, _, let predecessor, _) where predecessor != nil && cancelledAt == nil && id == 3:
                        cancelledAt = id
                        withUnsafeCurrentTask { $0?.cancel() }
                    default: break
                    }
                }
            } catch is CancellationError {
                return (failures, cancelledAt)
            }
            Issue.record("The check was not cancelled")
            return (failures, cancelledAt)
        }
        let result = try await task.value
        #expect(result.cancelledAt == 3)
        #expect(result.failures == 1)
    }
}
