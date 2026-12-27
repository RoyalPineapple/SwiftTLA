@testable import SwiftTLA
@testable import CheckFixtures
import Testing

/// The check behind the built-in claim "every input leads to idle", run on the running model's own steps, and the
/// step guard it lets the runtime keep only for application runs.
struct SettleCheckTests {
    @Test("A process that finishes with an output settles after its final turn")
    func finalOutputIsDeliveredOnce() throws {
        let start = try Kettle.Machine.makeMachine()
        guard case .settles(let longest) = try Kettle.Machine._checkSettling(from: [start], maximumStates: 3)
        else { Issue.record("The finished kettle did not settle"); return }
        #expect(longest == 1)
    }

    @Test("An unfinished turn can keep sending the same output with no state change")
    func repeatedOutputKeepsRunning() throws {
        let start = try RepeatingSignal.Machine.makeMachine()
        guard case .runsForever(let path, let cycleStart) =
                try RepeatingSignal.Machine._checkSettling(from: [start], maximumStates: 3)
        else { Issue.record("The repeating signal settled"); return }
        #expect(path.last?.machine.snapshot == path[cycleStart].machine.snapshot)
        #expect(path.count - cycleStart == 2)
    }

    @Test("The settling lasso keeps both fair turns that have the same endpoints")
    func parallelTurns() throws {
        let start = try ParallelTurns.Machine.makeMachine()
        guard case .runsForever(let path, let cycleStart) =
                try ParallelTurns.Machine._checkSettling(from: [start], maximumStates: 3)
        else { Issue.record("ParallelTurns settled"); return }
        let taken = path.dropFirst(cycleStart + 1).compactMap(\.action)
        #expect(Set(taken).count == 2)
        #expect(path.last?.machine.snapshot == path[cycleStart].machine.snapshot)
        guard case .stateLimitReached = try ParallelTurns.Machine._checkSettling(from: [start], maximumStates: 2)
        else { Issue.record("settling passed its state budget"); return }
    }

    @Test("A service's unchanged answer is seen by the concrete ordinary check")
    func observesRepliesDuringExpansion() throws {
        let start = try ServicePoll.Machine.makeMachine()
        let observation = ServiceReplyEvidence()
        var request = CheckRequest<ServicePoll.Machine>("ServicePoll", checking: Set(ServicePoll.Machine.Property.allCases),
            deadlock: nil, starts: { _ in .init(states: [start], failures: []) })
        request.serviceReplies = observation
        let result = try request.checkReport(initial: [start], maximumStates: 100)
        guard case .exhausted = result.outcome else { Issue.record("service graph did not finish"); return }
        #expect(observation.stutters)
        #expect(observation.answer == nil)
        observation.complete()
        #expect(observation.answer == true)
        #expect(try ServicePoll.Machine._serviceAnswerMayChangeNothing(from: [start], maximumStates: 100) == true)
    }

    @Test("Inside steps that repeat for ever after an input give the cycle, from a start back to its first state")
    func pumpRunsForever() throws {
        let start = try RunawayCounter.Machine.makeMachine()
        guard case .runsForever(let path, let cycleStart) =
                try RunawayCounter.Machine._checkSettling(from: [start], maximumStates: 100)
        else { Issue.record("RunawayCounter settled"); return }
        #expect(path.first?.action == nil)
        #expect(path.count - 1 - cycleStart == 3)
        #expect(path.last?.machine.snapshot == path[cycleStart].machine.snapshot)
        #expect(path.map(\.machine.state.turn) == [0, 0, 1, 2, 0])
    }

    @Test("A model with no input is left alone, though its process runs for ever")
    func spinnerTakesNoInput() throws {
        let start = try Spinner.Machine.makeMachine()
        guard case .takesNoInput = try Spinner.Machine._checkSettling(from: [start], maximumStates: 100)
        else { Issue.record("Spinner was judged"); return }
    }

    @Test("A countdown settles, and its longest run is its start")
    func countdownSettles() throws {
        let start = try BudgetCountdown.Machine.makeMachine(configuration: .init(start: 4))
        guard case .settles(let longest) = try BudgetCountdown.Machine._checkSettling(from: [start], maximumStates: 100)
        else { Issue.record("BudgetCountdown did not settle"); return }
        #expect(longest == 4)
    }

    @Test("A run longer than the guard is a finding, from the state the run starts at")
    func runPastTheGuard() throws {
        let limit = SystemScheduling.maximumInsideSteps()
        let start = try BudgetCountdown.Machine.makeMachine(configuration: .init(start: limit + 1))
        guard case .runsPastGuard(let path, let steps, let guardSteps) =
                try BudgetCountdown.Machine._checkSettling(from: [start], maximumStates: limit + 10)
        else { Issue.record("The run past the guard was not found"); return }
        #expect(steps == limit + 1)
        #expect(guardSteps == limit)
        #expect(path.count == 2)
        #expect(path.last?.machine.state.remaining == limit + 1)
    }

    @Test("The library's own run of a model has no guard: a run past it finishes")
    func unguardedRunFinishes() throws {
        let limit = SystemScheduling.maximumInsideSteps()
        var machine = try BudgetCountdown.Machine.makeMachine(configuration: .init(start: limit + 1))
        var guarded = machine
        #expect(throws: MachineRunError.stillRunning(steps: limit)) { try guarded.send(.go) }
        try machine.sendTakingOnlyOutcome(.go)
        #expect(machine.state.remaining == 0)
    }

    @Test("A step waiting with .pending is not a step: the run stops, and the check agrees")
    func pendingWaitSettles() throws {
        var machine = try PendingHandoff.Machine.makeMachine()
        guard case .settles(let longest) = try PendingHandoff.Machine._checkSettling(from: [machine], maximumStates: 100)
        else { Issue.record("PendingHandoff did not settle"); return }
        #expect(longest == 1)
        try machine.send(.offer)
        #expect(machine.state.taken)
    }

    @Test("A member that waits with a turn that changes nothing keeps no one busy: its holder takes its input")
    func heldWaiterTakesInput() throws {
        var machine = try WaiterHost.Machine.makeMachine()
        guard case .settles = try WaiterHost.Machine._checkSettling(from: [machine], maximumStates: 100)
        else { Issue.record("WaiterHost did not settle"); return }
        try machine.send(.poke)  // Throws when the waiting member keeps the holder busy.
    }

    @Test("An input that adds copies starts a new run: the round robin keeps each turn fair within it")
    func copiesAddedByInput() throws {
        var pools = MemberIDPools()
        pools.sizes[ObjectIdentifier(CopyTicker.self)] = 2
        let room = try TickerRoom.Machine.makeMachine()
        let verdict = try MemberIDPools.$current.withValue(pools) {
            try TickerRoom.Machine._checkSettling(from: [room], maximumStates: 5_000)
        }
        if case .runsForever = verdict { Issue.record("The ticker copies were judged to run for ever") }
        var app = room
        try MemberIDPools.$current.withValue(pools) { try app.send(.add(id: MemberID<CopyTicker>.pool(2)[0])) }
    }

    @Test("A model whose input changes nothing still has an input: its process that loops from the start is found")
    func inputThatChangesNothing() throws {
        let start = try PingPump.Machine.makeMachine()
        guard case .runsForever = try PingPump.Machine._checkSettling(from: [start], maximumStates: 100)
        else { Issue.record("PingPump was not found to run for ever"); return }
    }

    @Test("A run that leaves the constraints is undecided, not a cycle of the last state inside them")
    func runLeavesConstraints() throws {
        let start = try ConstraintStop.Machine.makeMachine()
        guard case .noBound = try ConstraintStop.Machine._checkSettling(from: [start], maximumStates: 100)
        else { Issue.record("ConstraintStop was decided"); return }
    }

    @Test("A random pick that is no step is not taken: the run picks among the steps, so the input waits")
    func pickAmongSteps() async throws {
        let start = try MixedOnceGate.Machine.makeMachine()
        for _ in 0..<40 {
            let actor = try await MixedOnceGate.Machine.Actor(machine: start, handler: nil)
            try await actor.send(.poke)
            #expect(try await !actor.model.early)
        }
    }

    @Test("A turn taken in place that changes nothing is not taken for ever: the run stops, as the check says")
    func inPlaceWaitStops() throws {
        var machine = try GatedHost.Machine.makeMachine()
        guard case .settles = try GatedHost.Machine._checkSettling(from: [machine], maximumStates: 100)
        else { Issue.record("GatedHost did not settle"); return }
        try machine.send(.poke)
    }

    @Test("A long quiet stretch before a wait does not stop a send, on the model or in its holder")
    func longQuietStretch() throws {
        var waiter = try SlowWaiter.Machine.makeMachine()
        #expect(throws: Never.self) { try waiter.send(.arm) }
        var host = try SlowHost.Machine.makeMachine()
        #expect(throws: Never.self) { try host.send(.poke) }
    }

    @Test("A member turn that can only write back what it holds keeps its holder from no input")
    func stutteringMemberLeavesHolderFree() throws {
        let graph = try ReachabilityGraph(initialMachines: RePokeHost.Machine.initialMachines(), maximumStates: 64)
        #expect(!graph.safetyViolations.isEmpty)
        var machine = try RePokeHost.Machine.makeMachine()
        try machine.send(.poke)
        // The member settles at 3, so the second poke is taken, as the check allows.
        try machine.send(.poke)
    }

    @Test("A member that keeps writing the same value into an array is quiet, so its holder takes each input")
    func arrayStutterRests() throws {
        let start = try ArrayStutterHost.Machine.makeMachine()
        guard case .settles = try ArrayStutterHost.Machine._checkSettling(from: [start], maximumStates: 64)
        else { Issue.record("ArrayStutterHost was not found to settle"); return }
        // The turn runs in place and counts as a step until the guard, whose quiet test compares the state.
        var machine = try ArrayStutterHost.Machine.makeMachine()
        try machine.send(.poke)
        try machine.send(.poke)
        #expect(try machine._liveState.pokes == 2)
        #expect(try machine._liveState.member.cells == [2])
    }

    @Test("A turn that writes back the values it found is no step, in place or on a copy, so the run ends")
    func sameValueWrites() throws {
        var counter = try CappedCounter.Machine.makeMachine()
        try counter.send(.arm)
        var host = try CappedHost.Machine.makeMachine()
        try host.send(.poke)
        var collector = try CollectorHost.Machine.makeMachine()
        try collector.send(.poke)
        guard case .settles = try CappedHost.Machine._checkSettling(from: [try CappedHost.Machine.makeMachine()],
                                                                   maximumStates: 40_000)
        else { Issue.record("CappedHost did not settle"); return }
    }

    @Test("A service prefix can prove a repeated answer, never a negative on the unobserved suffix")
    func servicePrefix() throws {
        typealias Machine = ServicePoll.Machine
        let root = try Machine.makeMachine()
        let rows = RunObservations<Machine>()
        let prefix = try rows.row(from: root, stopAtStutter: true)
        #expect(prefix == nil)
        let supplied = try #require(rows.captured(from: root))
        #expect(!supplied.complete)
        #expect(supplied.moves.last?.answered == true)
        #expect(supplied.moves.last?.next.snapshot == root.snapshot)
        let positive = try Machine._serviceAnswerMayChangeNothing(from: [root], maximumStates: 1, rows: rows)
        #expect(positive == true)
        rows.observations.recordLevelRead()
        let contextual = try Machine._serviceAnswerMayChangeNothing(from: [root], maximumStates: 1, rows: rows)
        #expect(contextual == nil)

        let interrupted = RunObservations<Machine>()
        let listener = ServiceReplyEvidence(recording: interrupted)
        var context = CheckingContext(registers: try root.initialCheckingRegisters())
        _ = try listener.visit(root, checking: &context, { _, _ in false },
            onEvaluationFailure: { _, reason in throw reason })
        let before = try #require(interrupted.captured(from: root))
        let verdict = try Machine._serviceAnswerMayChangeNothing(from: [root], maximumStates: 100, rows: interrupted)
        #expect(verdict == (interrupted.stutters ? true : nil))
        #expect(interrupted.captured(from: root)?.moves.count == before.moves.count)
    }

    @Test("The physical prefix reaches the later cycle start after the outside input")
    func concreteDiscoveryAndLoop() throws {
        typealias Machine = RunawayCounter.Machine
        let start = try Machine.makeMachine()
        let rows = RunObservations<Machine>()
        var checking = ModelChecks<Machine.Property>(properties: [], checkDeadlock: false)
        checking.serviceReplies = ServiceReplyEvidence(recording: rows)
        _ = try CheckerRun.run(initialMachines: [start], maximumStates: 100, checking: checking,
                               stopOnViolation: false) { _ in }
        guard case .runsForever(let path, let anchor) = try Machine._checkSettling(
            from: [start], maximumStates: 100, rows: rows)
        else { Issue.record("The physical cycle did not replay"); return }
        #expect(anchor > 0)
        #expect(path.last?.machine.snapshot == path[anchor].machine.snapshot)
        #expect(path.first?.action == nil)
        #expect(path.count - anchor - 1 == 3)
        for (one, other) in zip(path, path.dropFirst()) {
            let row = try #require(rows.captured(from: one.machine))
            #expect(row.moves.contains { $0.action == other.action && $0.next.snapshot == other.machine.snapshot })
        }
    }
}
