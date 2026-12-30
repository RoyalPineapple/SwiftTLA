@testable import SwiftTLA
@testable import CheckFixtures
import Testing

/// The check behind the built-in claim "every input leads to idle", run on the running model's own steps, and the
/// step guard it lets the runtime keep only for application runs.
struct SettleCheckTests {
    @Test func refusedArmDoesNotCountAPoke() throws {
        var gated = GatedWaiter()
        try gated.arm()
        var fast = GatedHost(waiter: gated, pokes: 0)
        #expect(throws: Refusal.self) { try fast.poke() }
        #expect(fast.pokes == 0 && fast.waiter.armed)

        var counting = SlowWaiter()
        try counting.arm()
        var slow = SlowHost(waiter: counting, pokes: 0)
        #expect(throws: Refusal.self) { try slow.poke() }
        #expect(slow.pokes == 0 && slow.waiter.armed && slow.waiter.count == 0)
    }

    @Test("A process that finishes with an output settles after its final turn")
    func finalOutputIsDeliveredOnce() throws {
        let start = try Kettle(configuredWith: .init())
        guard case .settles(let longest) = try Kettle._checkSettling(from: [start], maximumStates: 3)
        else { Issue.record("The finished kettle did not settle"); return }
        #expect(longest == 1)
    }

    @Test("An unfinished turn can keep sending the same output with no state change")
    func repeatedOutputKeepsRunning() throws {
        let start = try RepeatingSignal(configuredWith: .init())
        guard case .runsForever(let path, let cycleStart) =
                try RepeatingSignal._checkSettling(from: [start], maximumStates: 3)
        else { Issue.record("The repeating signal settled"); return }
        #expect(path.last?.machine.snapshot == path[cycleStart].machine.snapshot)
        #expect(path.count - cycleStart == 2)
        let pulse = try #require(path.last)
        #expect(pulse.machine.snapshot == path[cycleStart].machine.snapshot)
        let action = try #require(pulse.action)
        var sent: [TransitionEffectObservation] = []
        try pulse.machine.visitOutcomes(for: action) { event in
            if case .step(let step) = event { sent += step.outputs }
            return true
        }
        try #require(sent.count == 1)

        // Two observations at the same endpoint. The first is silent even
        // though this state's arrival carried a pulse. Only the second moves.
        var evidence = RunEvidence<RepeatingSignal>()
        let id = evidence.intern(pulse.machine)
        evidence.begin(id)
        evidence.observe(.attempt(action), at: id, from: pulse.machine, permitted: nil)
        for outputs in [[], sent] {
            let move = MachineStep(action: action, successor: pulse.machine, outputs: outputs)
            evidence.observe(.step(move), at: id, from: pulse.machine, permitted: nil)
            #expect(evidence.turns.count == (outputs.isEmpty ? 0 : 1))
        }
    }

    @Test("An input may change the roster, but a change on an inside edge resets per-turn fairness")
    func runObligations() {
        let graph = SwiftTLA.StateGraph(count: 3, offsets: [0, 1, 3, 4], targets: [2, 2, 3, 1], initial: [1])
        let mask = InsideRun.inside([-1, 1, 0, -1])
        #expect(mask == [false, true, true, false])
        let claim = InsideRun.cycleClaim(graph: graph, keeping: mask)
        #expect(claim.kind == .alwaysEventually && claim.states == [true, false, true])
        #expect(InsideRun.hasFairCycle(.violated) == true)
        #expect(InsideRun.hasFairCycle(.satisfied) == false)
        #expect(InsideRun.hasFairCycle(.vacuous) == nil)
        #expect(InsideRun.hasFairCycle(.unavailable) == nil)
        #expect(InsideRun.weakObligations(graph: graph, keeping: mask, counts: [0, 2, 2], turns: 2) == [0, 1])
        #expect(InsideRun.weakObligations(graph: graph, keeping: mask, counts: [0, 2, 1], turns: 2) == [-1])
        #expect(!InsideRun.progresses(turn: -1, obligation: -1))
        #expect(!InsideRun.progresses(turn: 1, obligation: 0))
        #expect(InsideRun.progresses(turn: 1, obligation: 1))
        #expect(InsideRun.progresses(turn: 1, obligation: -1))
    }

    @Test("A finite guard requires a complete scope, but a cycle still needs the fair judge")
    func guardScope() throws {
        // ActorSettling's chain has two inside slots. It runs past guard 1, exactly to guard 2.
        for limit in 1...2 {
            let chain = try InsideRun.run(.init(count: 3, offsets: [0, 1, 2, 2], targets: [2, 3],
                                               keeping: [true, true], limit: limit, leavesScope: false))
            #expect(chain.decision == (limit == 1 ? .pastGuard : .longest))
            #expect(chain.steps == 2 && chain.origin == 1)
        }
        let cycle = try InsideRun.run(.init(count: 1, offsets: [0, 1], targets: [1],
                                           keeping: [true], limit: 1, leavesScope: true))
        #expect(cycle.decision == .cycle)
    }

    @Test("The settling lasso keeps both fair turns that have the same endpoints")
    func parallelTurns() throws {
        let start = try ParallelTurns(configuredWith: .init())
        guard case .runsForever(let path, let cycleStart) =
                try ParallelTurns._checkSettling(from: [start], maximumStates: 3)
        else { Issue.record("ParallelTurns settled"); return }
        let taken = path.dropFirst(cycleStart + 1).compactMap(\.action)
        #expect(Set(taken).count == 2)
        #expect(path.last?.machine.snapshot == path[cycleStart].machine.snapshot)
        guard case .stateLimitReached = try ParallelTurns._checkSettling(from: [start], maximumStates: 2)
        else { Issue.record("settling passed its state budget"); return }
    }

    @Test("Inside steps that repeat for ever after an input give the cycle, from a start back to its first state")
    func pumpRunsForever() throws {
        let start = try RunawayCounter(configuredWith: .init())
        guard case .runsForever(let path, let cycleStart) =
                try RunawayCounter._checkSettling(from: [start], maximumStates: 100)
        else { Issue.record("RunawayCounter settled"); return }
        #expect(path.first?.action == nil)
        #expect(path.count - 1 - cycleStart == 3)
        #expect(path.last?.machine.snapshot == path[cycleStart].machine.snapshot)
        #expect(path.map(\.machine.turn) == [0, 0, 1, 2, 0])
    }

    @Test("A model with no input is left alone, though its process runs for ever")
    func spinnerTakesNoInput() throws {
        let start = try Spinner(configuredWith: .init())
        guard case .takesNoInput = try Spinner._checkSettling(from: [start], maximumStates: 100)
        else { Issue.record("Spinner was judged"); return }
    }

    @Test("A countdown settles, and its longest run is its start")
    func countdownSettles() throws {
        let start = try BudgetCountdown(configuredWith: .init(start: 4))
        guard case .settles(let longest) = try BudgetCountdown._checkSettling(from: [start], maximumStates: 100)
        else { Issue.record("BudgetCountdown did not settle"); return }
        #expect(longest == 4)
    }

    @Test("A run longer than the guard is a finding, from the state the run starts at")
    func runPastTheGuard() throws {
        let limit = SystemScheduling.maximumInsideSteps()
        let start = try BudgetCountdown(configuredWith: .init(start: limit + 1))
        guard case .runsPastGuard(let path, let steps, let guardSteps) =
                try BudgetCountdown._checkSettling(from: [start], maximumStates: limit + 10)
        else { Issue.record("The run past the guard was not found"); return }
        #expect(steps == limit + 1)
        #expect(guardSteps == limit)
        #expect(path.count == 2)
        #expect(path.last?.machine.remaining == limit + 1)
    }

    @Test("The library's own run of a model has no guard: a run past it finishes")
    func unguardedRunFinishes() throws {
        let limit = SystemScheduling.maximumInsideSteps()
        var machine = try BudgetCountdown(configuredWith: .init(start: limit + 1))
        var guarded = machine
        #expect(throws: MachineRunError.stillRunning(steps: limit)) { try guarded.send(.go) }
        try machine.sendTakingOnlyOutcome(.go)
        #expect(machine.remaining == 0)
    }

    @Test("A step waiting with .pending is not a step: the run stops, and the check agrees")
    func pendingWaitSettles() throws {
        var machine = try PendingHandoff(configuredWith: .init())
        guard case .settles(let longest) = try PendingHandoff._checkSettling(from: [machine], maximumStates: 100)
        else { Issue.record("PendingHandoff did not settle"); return }
        #expect(longest == 1)
        try machine.send(.offer)
        #expect(machine.taken)
    }

    @Test("A member that waits with a turn that changes nothing keeps no one busy: its holder takes its input")
    func heldWaiterTakesInput() throws {
        var machine = try _CheckedSubject<WaiterHost>(configuredWith: .init())
        guard case .settles = try _CheckedSubject<WaiterHost>._checkSettling(from: [machine], maximumStates: 100)
        else { Issue.record("WaiterHost did not settle"); return }
        try machine.send(.poke)  // Throws when the waiting member keeps the holder busy.
    }

    @Test("An input that adds copies starts a new run: the round robin keeps each turn fair within it")
    func copiesAddedByInput() throws {
        let starts = try _CheckedSubject<TickerRoom>.initialMachines(configuration: .init(), copies: ["tickers": 2])
        let room = try #require(starts.first)
        let ids = MemberID<CopyTicker>.pool(3)
        #expect(try room.inputCandidates() == [.add(id: ids[0]), .add(id: ids[1])])
        #expect(try !room.isEnabled(.add(id: ids[2])))
        let verdict = try _CheckedSubject<TickerRoom>._checkSettling(from: starts, maximumStates: 5_000)
        // A tick can repeat arbitrarily often, but the always-enabled stopper
        // excludes every infinite ticking suffix under per-turn weak fairness.
        guard case .noBound = verdict else {
            Issue.record("An unfair ticking cycle has no finite bound")
            return
        }

        var app = try _CheckedSubject<TickerRoom>(configuredWith: .init())
        #expect(try app.isEnabled(.add(id: ids[2])))
        try app.send(.add(id: ids[2]))
        #expect(try app._systemModelForStep().tickers[ids[2]]?.stopped == true)
        #expect(try !app.isEnabled(.add(id: ids[2])))
        #expect(try room.inputCandidates() == [.add(id: ids[0]), .add(id: ids[1])])
    }

    @Test("A model whose input changes nothing still has an input: its process that loops from the start is found")
    func inputThatChangesNothing() throws {
        let start = try PingPump(configuredWith: .init())
        guard case .runsForever = try PingPump._checkSettling(from: [start], maximumStates: 100)
        else { Issue.record("PingPump was not found to run for ever"); return }
    }

    @Test("A run that leaves the constraints is undecided, not a cycle of the last state inside them")
    func runLeavesConstraints() throws {
        let start = try ConstraintStop(configuredWith: .init())
        guard case .noBound = try ConstraintStop._checkSettling(from: [start], maximumStates: 100)
        else { Issue.record("ConstraintStop was decided"); return }
    }

    @Test("A random pick that is no step is not taken: the run picks among the steps, so the input waits")
    func pickAmongSteps() async throws {
        let start = try _CheckedSubject<MixedOnceGate>(configuredWith: .init())
        for _ in 0..<40 {
            let actor = try await _CheckedSubject<MixedOnceGate>.Actor(machine: start, handler: nil)
            try await actor.send(.poke)
            #expect(try await !actor.model.early)
        }
    }

    @Test("A turn taken in place that changes nothing is not taken for ever: the run stops, as the check says")
    func inPlaceWaitStops() throws {
        var machine = try _CheckedSubject<GatedHost>(configuredWith: .init())
        guard case .settles = try _CheckedSubject<GatedHost>._checkSettling(from: [machine], maximumStates: 100)
        else { Issue.record("GatedHost did not settle"); return }
        try machine.send(.poke)
    }

    @Test("A long quiet stretch before a wait does not stop a send, on the model or in its holder")
    func longQuietStretch() throws {
        var waiter = try SlowWaiter(configuredWith: .init())
        #expect(throws: Never.self) { try waiter.send(.arm) }
        var host = try _CheckedSubject<SlowHost>(configuredWith: .init())
        #expect(throws: Never.self) { try host.send(.poke) }
    }

    @Test("A member turn that can only write back what it holds keeps its holder from no input")
    func stutteringMemberLeavesHolderFree() throws {
        let graph = try ReachabilityGraph(initialMachines: _CheckedSubject<RePokeHost>.initialMachines(), maximumStates: 64)
        #expect(!graph.safetyViolations.isEmpty)
        var machine = try _CheckedSubject<RePokeHost>(configuredWith: .init())
        try machine.send(.poke)
        // The member settles at 3, so the second poke is taken, as the check allows.
        try machine.send(.poke)
    }

    @Test("A member that keeps writing the same value into an array is quiet, so its holder takes each input")
    func arrayStutterRests() throws {
        let start = try _CheckedSubject<ArrayStutterHost>(configuredWith: .init())
        guard case .settles = try _CheckedSubject<ArrayStutterHost>._checkSettling(from: [start], maximumStates: 64)
        else { Issue.record("ArrayStutterHost was not found to settle"); return }
        // The turn runs in place and counts as a step until the guard, whose quiet test compares the state.
        var machine = try _CheckedSubject<ArrayStutterHost>(configuredWith: .init())
        try machine.send(.poke)
        try machine.send(.poke)
        #expect(try machine._liveState.pokes == 2)
        #expect(try machine._liveState.member.cells == [2])
    }

    @Test("A turn that writes back the values it found is no step, in place or on a copy, so the run ends")
    func sameValueWrites() throws {
        var counter = try CappedCounter(configuredWith: .init())
        try counter.send(.arm)
        var host = try _CheckedSubject<CappedHost>(configuredWith: .init())
        try host.send(.poke)
        var collector = try _CheckedSubject<CollectorHost>(configuredWith: .init())
        try collector.send(.poke)
        guard case .settles = try _CheckedSubject<CappedHost>._checkSettling(from: [try _CheckedSubject<CappedHost>(configuredWith: .init())],
                                                                   maximumStates: 40_000)
        else { Issue.record("CappedHost did not settle"); return }
    }

    @Test("An enabled linked receiver lets the actor accept another input while the first message waits")
    func exemptDelivery() throws {
        typealias Machine = _CheckedSubject<RoomyLinkedDoorbell>
        let first = try MachineRun<Machine>().input(.press, to: Machine(configuredWith: .init())).machine
        #expect(first.snapshot.queues.map(\.pending.count) == [0, 1])
        var evidence = RunEvidence<Machine>()
        let root = try #require(try evidence.permitted(first))
        let actor = try CheckerRun.actor(from: [root], maximumStates: 10, evidence: &evidence)
        let moves = evidence.sources[root].turns
        let receiver = try #require(moves.first { evidence.turns[$0].inside != nil })
        let site = try #require(evidence.turns[receiver].inside)
        #expect(first.layout.exempt.contains(site))
        #expect(evidence.sources[root].activity == .quiet)
        let input = try #require(moves.first { evidence.turns[$0].inside == nil })
        let destination = try #require(evidence.move(at: input)?.target)
        #expect(evidence.machine(at: destination).snapshot.queues.map(\.pending.count) == [0, 2])
        let scoped = try #require(actor.selection)
        #expect(scoped.slots.contains(receiver))
        #expect(scoped.slots.contains(input))
        guard case .settles(let longest) = try actor.verdict() else {
            Issue.record("The two rings failed to drain")
            return
        }
        #expect(longest == 4)
    }

    @Test("A busy input is absent from the actor prefix and its constrained inside escape remains undecided")
    func busyPrefix() throws {
        typealias Machine = ConstraintStop
        let start = try Machine(configuredWith: .init())
        var checking = ModelChecks<Machine.Property>(properties: [], checkDeadlock: false)
        checking.collectRuns = true
        let result = try CheckerRun.validate(initialMachines: [start], maximumStates: 100,
            checking: checking.retainingGraph, stopOnViolation: false, stopOnReachability: false,
            fairness: [], retaining: true) { _ in }
        var evidence = try #require(result.summary.runEvidence as? RunEvidence<Machine>)
        let full = try #require(result.graph)
        #expect(full.topology.count == 6)
        let actor = try CheckerRun.actor(from: [0], maximumStates: 100, evidence: &evidence)
        let selected = try #require(actor.selection)
        #expect(selected.sources.map { evidence.machine(at: $0).count } == [0, 1, 2])
        #expect(selected.sources.map { evidence.machine(at: $0).pokes } == [0, 0, 0])
        #expect(selected.sources.allSatisfy { evidence.sources[$0].activity == .busy })
        #expect(actor.leavesScope)
        // The two visible increments exceed guard 1. The next one leaves
        // the checked scope, so their length alone cannot establish a bound.
        let run = try InsideRun.run(.init(count: actor.graph.count, offsets: actor.graph.offsets,
            targets: actor.graph.targets, keeping: InsideRun.inside(actor.turns), limit: 1, leavesScope: actor.leavesScope))
        #expect(run.steps == 2 && run.origin == 1)
        #expect(run.decision == .noBound)
        guard case .noBound = try actor.verdict() else {
            Issue.record("A constrained-out inside step must not establish settling")
            return
        }
    }

    @Test("Supplemental actor slots retain both constraint outcomes across changes of root")
    func supplementalPermissions() throws {
        typealias Machine = _CheckedSubject<HolderAdmission>
        let start = try Machine(configuredWith: .init())
        var evidence = RunEvidence<Machine>()
        let permitted = try evidence.permitted(start)
        let root = try #require(permitted)
        let first = try CheckerRun.actor(from: [root], maximumStates: 2, evidence: &evidence)
        #expect(first.graph.targets == [2])
        let selected = try #require(first.selection)
        #expect(selected.sources.count == 2)
        let raised = try #require(selected.sources.last)
        #expect(try evidence.machine(at: raised)._liveState.latch.raised)
        let moves = evidence.sources[root].turns.compactMap { evidence.move(at: $0) }
        #expect(moves.map(\.action) == [.touch, .flip])
        #expect(moves.map(\.permitted) == [false, true])
        #expect(evidence.sources[raised].turns.map { evidence.move(at: $0)?.permitted } == [false, false])
        let later = try CheckerRun.actor(from: [raised], maximumStates: 1, evidence: &evidence)
        #expect(later.graph.count == 1 && later.graph.targets.isEmpty)
        #expect(!later.leavesScope)
        #expect(evidence.turns.count == 4)
    }

    @Test("A VIEW self-edge asks for the missing concrete suffix, keeping every physical turn")
    func redirectedRows() throws {
        typealias Machine = RunawayCounter
        let start = try Machine(configuredWith: .init())
        var checking = ModelChecks<Machine.Property>(properties: [], checkDeadlock: false)
        checking.collectRuns = true
        let result = try CheckerRun.validate(initialMachines: [start], maximumStates: 100,
            checking: checking.retainingGraph, stopOnViolation: false, stopOnReachability: false,
            fairness: [], retaining: true, identity: { machine, _ in machine.started }) { _ in }
        let retained = try #require(result.graph)
        #expect(retained.topology.targets == [2, 2])
        var evidence = try #require(result.summary.runEvidence as? RunEvidence<Machine>)
        // Only the two representatives have been expanded. The first
        // redirected arrival is turn 1, distinct from its VIEW leader.
        try #require(evidence.sources.map(\.complete) == [true, true, false])
        #expect(evidence.machine(at: 2).turn == 1)
        guard case .runsForever(let path, let anchor) = try Machine._checkSettling(
            from: [start], maximumStates: 4, evidence: &evidence) else {
            Issue.record("An omitted concrete row did not produce its full fair cycle")
            return
        }
        #expect(path.map(\.machine.turn) == [0, 0, 1, 2, 0])
        #expect(anchor == 1)
        #expect(evidence.sources.map(\.complete) == [true, true, true, true])
        #expect(evidence.turns.count == 4)
        #expect(retained.topology.targets == [2, 2])
    }

    @Test("The physical prefix reaches the later cycle start after the outside input")
    func concreteDiscoveryAndLoop() throws {
        typealias Machine = RunawayCounter
        let start = try Machine(configuredWith: .init())
        var checking = ModelChecks<Machine.Property>(properties: [], checkDeadlock: false)
        checking.collectRuns = true
        let result = try CheckerRun.validate(initialMachines: [start], maximumStates: 100,
            checking: checking.retainingGraph,
            stopOnViolation: false, stopOnReachability: false, fairness: [], retaining: true) { _ in }
        let retained = try #require(result.graph)
        let graph = try retained.project(machine: start, starts: [start], checking: checking,
            behavior: .initialAndNext, fairness: [], summary: result.summary)
        let collected = try #require(result.summary.runEvidence as? RunEvidence<Machine>)
        #expect(!collected.incomplete)
        // The disabled count at the root and disabled start after it still
        // occupy their declared positions. No binding roster is rebuilt.
        #expect(collected.sources.count == 4)
        for (id, source) in collected.sources.enumerated() {
            #expect(source.sawInput)
            #expect(source.turnCount == 1)
            let sites = collected.turns[source.turns].map(\.inside)
            #expect(sites == (collected.machine(at: id).started ? [1] : [nil]))
        }
        var aligned = collected
        let projection = try CheckerRun.actor(from: [0], maximumStates: 100, evidence: &aligned)
        #expect(projection.selection == nil)
        #expect(projection.graph == retained.topology)
        retained.topology.targets.withUnsafeBufferPointer { primary in
            projection.graph.targets.withUnsafeBufferPointer { actor in
                #expect(primary.baseAddress == actor.baseAddress)
            }
        }
        guard case .runsForever(let actual, let cycle) = try projection.verdict() else {
            Issue.record("The original slots did not produce the cycle")
            return
        }
        #expect(actual.map(\.machine.turn) == [0, 0, 1, 2, 0])
        #expect(actual[cycle].machine.snapshot == actual.last?.machine.snapshot)
        // Swapped groups can visit the same machine in a different order. A scoped
        // witness must still name each original action and concrete endpoint.
        var evidence = RunEvidence<Machine>()
        let other = collected.machine(at: try #require(collected.sources.indices.last))
        #expect(other.snapshot != start.snapshot)
        evidence.intern(other)
        evidence.include(collected)
        let permitted = try evidence.permitted(start)
        let roots = try #require(permitted)
        #expect(roots != 0)
        guard case .runsForever(let path, let anchor) = try Machine._checkSettling(
            from: [start], maximumStates: 100, evidence: &evidence)
        else { Issue.record("The physical cycle did not replay"); return }
        #expect(anchor > 0)
        #expect(path.first?.machine.snapshot == start.snapshot)
        #expect(path.map(\.machine.turn) == [0, 0, 1, 2, 0])
        #expect(evidence.sources.count == collected.sources.count)
        #expect(evidence.turns.count == collected.turns.count)
        #expect(path.last?.machine.snapshot == path[anchor].machine.snapshot)
        #expect(path.first?.action == nil)
        #expect(path.count - anchor - 1 == 3)
        #expect(actual.map(\.action) == path.map(\.action))
        #expect(cycle == anchor)
        let edges = graph.transitions
        for (one, other) in zip(path, path.dropFirst()) {
            let moves = try #require(edges[one.machine.snapshot])
            #expect(moves.contains { $0.action == other.action && $0.target == other.machine.snapshot })
        }
    }
}
