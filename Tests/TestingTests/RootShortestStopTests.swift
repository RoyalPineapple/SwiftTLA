@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLATesting
import Testing

@TLAModel
struct ShortestStopProcess {
    private(set) var phase = 0

    @Process private static func run() async throws {
        try await choose()
        try await finish()
    }

    @Step private mutating func choose() throws {
        let branch = try #oneOf(1...2)
        phase = branch
    }

    @Step private mutating func finish() throws {
        try #when(phase == 1)
        phase = 3
    }
}

@TLAModel
struct ShortestStopOwner {
    @Owned private(set) var job = ShortestStopProcess()

    @Invariant var neverFinished: Bool { job.phase != 3 }
}

/// Two debug values, one class: only the count is seen.
@TLAModel
struct ShortestStopChime {
    private(set) var count = 0
    private(set) var debug = 0

    @Action mutating func ring() throws -> Int {
        try #when(count < 2)
        let bit = try #oneOf(0...1)
        debug = bit
        count += 1
        return count
    }
}

@Fair @TLAModel
struct ShortestStopRinger {
    @Linked var chime: ShortestStopChime
    private(set) var phase = 0
    private(set) var rung = 0

    @Process private mutating func run() async throws {
        try await choose()
        try await finish()
        rung = try await chime.ring()
    }

    @Step private mutating func choose() throws {
        let branch = try #oneOf(1...2)
        phase = branch
    }

    @Step private mutating func finish() throws {
        try #when(phase == 1)
        phase = 3
    }
}

/// The shorter stop of ShortestStopOwner, beside a linked member that reduces.
@TLAModel
struct ReducedShortestStopOwner {
    @Linked var chime = ShortestStopChime()
    @Owned private(set) var job = ShortestStopRinger(chime: \Self.$chime)

    @Invariant var neverFinished: Bool { job.phase != 3 }
}

/// The first branch reaches phase 4 and then phase 5; the second branch stops. The constraint excludes phase 4, so a
/// check probes its temporal properties there.
@TLAModel
struct StoppingProcess {
    private(set) var phase = 0

    @Constraint var belowFour: Bool { phase != 4 }

    @Process private static func run() async throws {
        try await choose()
        try await finish()
    }

    @Step private mutating func choose() throws {
        let branch = try #oneOf(1...2)
        phase = branch
    }

    @Step private mutating func finish() throws {
        try #when(phase == 1)
        let next = try #oneOf(4...5)
        phase = next
    }
}

/// Phase 4 fails a temporal property and phase 5 an invariant, and both arrive from the source that the stop replaces.
@TLAModel
struct TemporalShortestStopOwner {
    @Owned private(set) var job = StoppingProcess()

    @Invariant var neverFive: Bool { job.phase != 5 }
    @Temporal var neverFour: TemporalProperty { .always(job.phase != 4) }
}

/// The first branch reaches phase 4 and then phase 5; the second branch finishes without stopping.
@TLAModel
struct UnstoppedProcess {
    private(set) var phase = 0

    @Process private static func run() async throws {
        try await choose()
        try await finish()
    }

    @Step private mutating func choose() throws {
        let branch = try #oneOf(1...2)
        phase = branch
    }

    @Step private mutating func finish() throws {
        if phase == 1 {
            let next = try #oneOf(4...5)
            phase = next
        } else {
            phase = 6
        }
    }
}

@TLAModel
struct UnstoppedOwner {
    @Owned private(set) var job = UnstoppedProcess()

    @Invariant var neverFive: Bool { job.phase != 5 }
}

struct RootShortestStopTests {
    private typealias Machine = ShortestStopOwner.Machine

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
        let search = try request.checkReport(initial: starts, maximumStates: 100)
        guard case .counterexample(let witness) = search.outcome else {
            Issue.record("Expected a stopped process")
            return
        }
        try #require(witness.violations == [.deadlock])
        try #require(witness.trace.count == 2)
        #expect(witness.trace[1].state == choices[1].machine.snapshot)
        #expect(search.deadlockResult?.observed == .violated)
        let report = try SwiftTLATesting.CheckReport(model: request.name, search: search, describedBy: root, claims: selection)
        #expect(report.outcome == .stopped)
        let steps = try #require(report.trace).steps
        try #require(steps.count == 2)
        let turn = try #require(steps[1].turn)

        // The recorded turn is the second choice's turn, and that choice leaves the process stopped.
        let stopped = choices[1].machine
        #expect(try stopped._recordedTurn(choices[1].action, from: root.snapshot, to: stopped.snapshot) == turn)
        let unfinished = try stopped._hasUnfinishedProcess
        let moves = try stopped.successors()
        let isStopped = try stopped._isStopped(hasSuccessor: !moves.isEmpty)
        #expect(unfinished && moves.isEmpty && isStopped)

        // With stopping unselected, the first source's next turn really does fail.
        let safety = CheckRequest<Machine>("ShortestStopOwner", checking: selection.checked, deadlock: nil)
        let longer = try safety.checkReport(initial: starts, maximumStates: 100)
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
        let summary = try MachineValidator.run(initialMachines: starts, maximumStates: 100,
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
        _ = try MachineValidator.run(initialMachines: starts, maximumStates: 100,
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
        typealias Temporal = TemporalShortestStopOwner.Machine
        let starts = try Temporal.initialMachines()
        let selection = try ClaimSelection<Temporal>(model: "TemporalShortestStopOwner",
                                                     selection: ["neverFive", "neverFour"])
        func run(deadlock: Bool) throws -> (MachineValidationSummary<Temporal.Property>, events: [String]) {
            var events: [String] = []
            let summary = try MachineValidator.run(initialMachines: starts, maximumStates: 100,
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
        typealias Unstopped = UnstoppedOwner.Machine
        let starts = try Unstopped.initialMachines()
        let selection = try ClaimSelection<Unstopped>(model: "UnstoppedOwner", selection: ["neverFive"])
        func run(deadlock: Bool) throws -> (MachineValidationSummary<Unstopped.Property>, failures: Int, stops: Int) {
            var failures = 0, stops = 0
            let summary = try MachineValidator.run(initialMachines: starts, maximumStates: 100,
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
        typealias Unstopped = UnstoppedOwner.Machine
        let starts = try Unstopped.initialMachines()
        let selection = try ClaimSelection<Unstopped>(model: "UnstoppedOwner", selection: ["neverFive"])
        // The arrival at phase 4 is the first successor of the source whose next successor fails.
        let task = Task.detached { () throws -> (failures: Int, cancelledAt: Int?) in
            var failures = 0
            var cancelledAt: Int?
            do {
                _ = try MachineValidator.run(initialMachines: starts, maximumStates: 100,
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
