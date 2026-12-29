// The built-in claim "every input leads to idle": after any input, and after the start, the model's inside steps stop.
//
// A `send` (and every run of a `MachineActor`) takes its input, then inside steps, one at a time, until none can run
// (`MachineRun.run`). A model whose inside steps can go on forever never gives `send` back. This check walks the
// running machine's successors. It accepts inputs only between actor runs, after the actor's own inside steps
// have finished. It looks for a cycle of inside steps that the run could follow for ever. Like every claim, it holds within
// the model's `@Constraint` and `@ActionConstraint`. But the running model never reads them: an inside step that leaves
// them takes a run out of the checked scope, so the claim is then undecided, not held.
//
// The run takes inside steps round robin, so it never leaves one waiting for ever while it can run: weak fairness for
// each turn of each member. A cycle the round robin would leave is no finding. A cycle where every turn that can run
// in each of its states is taken somewhere along it is. A step with several outcomes may take any of them (the running
// model picks at random), so a cycle through one outcome of a step counts, as it does for the checker's other claims:
// the model can run for ever, though a random run leaves such a cycle in the end.
//
// The round robin is weakly fair only while the turns keep their places: a run whose number of turns changes (copies
// that come and go) starts its order again, and may then pass a turn over for good. For such a model every cycle of
// inside steps counts. A cycle the round robin leaves has no bound the check can compare with the step guard, so it
// leaves the claim undecided.

/// What the check of "every input leads to idle" found.
package enum _SettleVerdict<Machine: LiveMachine> {
    package typealias Path = [(action: Machine.Action?, machine: Machine, receipt: TurnReceipt?)]
    /// Every run stops. `longestRun` is the most inside steps any run takes after its input, or after the start.
    case settles(longestRun: Int)
    /// From the start, the steps of `path` (its first entry a starting state, with no action) reach a state from which
    /// the inside steps after `cycleStart` repeat for ever: the last entry is the state at `cycleStart` again. An
    /// action is nil for a starting state; an inside step names the action the checker gives the same step, or nil
    /// when it has none.
    case runsForever(path: Path, cycleStart: Int)
    /// Every run stops, but from the last state of `path` one run can take `steps` inside steps: more than the guard
    /// a running application's model stops at (`SystemScheduling.maximumInsideSteps`), `guard`.
    case runsPastGuard(path: Path, steps: Int, guard: Int)
    /// The running model reaches more than `maximumStates` states, so the check did not finish.
    case stateLimitReached
    /// The check cannot decide: the inside steps have a cycle that the round robin leaves, so there is no bound to
    /// compare with the step guard, or a run leaves the model's constraints, where the check did not look.
    case noBound
    /// The model has no input, so no `send` to hang: a model of a process that runs for ever on its own, which the
    /// claim leaves alone. Decided from the `@Action`s the model declares.
    case takesNoInput
}

extension LiveMachine {
    /// Checks that every run of the model stops, from each of `starts`. Linked members' inside steps count as the
    /// model's: their actors would run for ever too.
    package static func _checkSettling(from starts: [Self], maximumStates: Int) throws -> _SettleVerdict<Self> {
        var evidence = RunEvidence<Self>()
        return try _checkSettling(from: starts, maximumStates: maximumStates, evidence: &evidence)
    }

    package static func _checkSettling(from starts: [Self], maximumStates: Int,
                                       evidence: inout RunEvidence<Self>) throws -> _SettleVerdict<Self> {
        guard !evidence.incomplete else { return .noBound }
        // A model with an input runs from its start too, when its actor is made, even if no input is ever taken.
        guard try declaresInput(starts, evidence: evidence) else { return .takesNoInput }
        guard maximumStates > 0 else { return .stateLimitReached }
        let permitted = try starts.compactMap { try evidence.permitted($0) }
        guard !permitted.isEmpty else { return .settles(longestRun: 0) }
        do {
            let graph = try CheckerRun.actor(from: permitted, maximumStates: maximumStates, evidence: &evidence)
            return try graph.verdict()
        } catch ExplorationError.stateLimitExceeded {
            return .stateLimitReached
        } catch SettleCheckError.incomplete {
            return .noBound
        }
    }

    /// Whether the model declares an input (an `@Action`): a model with members passes one through, and a model
    /// without members accepts one of its actions from an application (its inside steps share its `Action`).
    private static func declaresInput(_ starts: [Self], evidence: RunEvidence<Self>) throws -> Bool {
        if let system = Self.self as? any ScheduledSystem.Type { return system.declaresInput }
        guard Self.self is any ActorMachine.Type else { return false }
        for start in starts {
            if let observed = evidence.sawInput(at: start) {
                if observed { return true }
            } else if try start.actionCandidates().contains(where: Self._isInput) {
                return true
            }
        }
        return false
    }
}

struct SettlingGraph<Machine: LiveMachine> {
    let graph: StateGraph
    let evidence: RunEvidence<Machine>
    /// Renumbering is required only when the actor's discovery scope differs.
    let selection: (sources: [Int], slots: [Int])?
    let turns: [Int]
    let discovery: Discovery
    let counts: [Int]
    let turnCount: Int
    let leavesScope: Bool

    /// The verdict on the explored states. The claim is "always eventually idle" over the inside steps alone, from
    /// every reached state (a point where the app stops sending), with each turn weakly fair, as the run's round robin
    /// keeps it. The checker's own liveness search decides it and builds the cycle.
    func verdict() throws -> _SettleVerdict<Machine> {
        guard counts.count == graph.count, turns.count == graph.targets.count else { throw SettleCheckError.noWitness }
        let keeping = InsideRun.inside(turns)
        // A finite longest run also proves eventual idleness, with or without
        // fairness. Only a physical cycle needs the fair-behavior reduction.
        let limit = SystemScheduling.maximumInsideSteps()
        let run = try InsideRun.run(.init(count: graph.count, offsets: graph.offsets, targets: graph.targets,
                                         keeping: keeping, limit: limit, leavesScope: leavesScope))
        switch run.decision {
        case .working: throw SettleCheckError.noWitness
        case .cycle: break
        case .noBound: return .noBound
        case .pastGuard:
            return .runsPastGuard(path: try steps(prefix(to: run.origin - 1)), steps: run.steps, guard: limit)
        case .longest: return .settles(longestRun: run.steps)
        }
        let states = Array(0..<graph.count)
        let obligations = InsideRun.obligations(graph: graph, keeping: keeping, counts: counts, turns: turnCount)
        let idle = InsideRun.idle(graph: graph, keeping: keeping)
        let liveness = TemporalGraphAdapter<Int, Int, Int>(
            graph: graph, actions: turns, redirects: Set(keeping.indices.filter { !keeping[$0] }),
            fairness: obligations.map { (scope: $0, isStrong: false) },
            takes: { slot, _, scope in InsideRun.progresses(turn: turns[slot], obligation: scope) },
            actionOrder: { $0 < $1 })
        let (analysis, trace) = try liveness.evaluate(.alwaysEventually { state, _ in idle[state] },
                                                     initialStates: states, renderScope: { "turn \($0)" })
        switch analysis.status {
        case .satisfied:
            return .noBound
        case .violated:
            guard let first = trace.path.first, !trace.loop.isEmpty else { throw SettleCheckError.noWitness }
            let start = try prefix(to: first - 1)
            let witness = Trace(path: start.path + trace.path.dropFirst(), loop: trace.loop, edges: start.edges + trace.edges)
            let path = try steps(witness)
            return .runsForever(path: path, cycleStart: witness.path.count - 1)
        case .unavailable, .vacuous:
            // Every reached state starts a fair behavior (an idle state stutters), so neither can happen here.
            throw SettleCheckError.unavailable(analysis.reason)
        }
    }

    /// Reuse the exact input or turn that first reached the arrival, even for two actions with the same target.
    private func prefix(to state: Int) throws -> Trace {
        try discovery.prefix(endingAt: state, root: { graph.initial.contains($0 + 1) },
            edge: { EngineGraphs.connects($1, from: $0 + 1, to: $2 + 1, in: graph) })
    }

    private func steps(_ trace: Trace) throws -> _SettleVerdict<Machine>.Path {
        let path = trace.path + trace.loop
        guard let first = trace.path.first, graph.initial.contains(first), path.count == trace.edges.count + 1,
              trace.loop.isEmpty || trace.loop.last == trace.path.last else { throw SettleCheckError.noWitness }
        return try path.enumerated().map { index, id in
            guard id > 0, id <= graph.count else { throw SettleCheckError.noWitness }
            let raw = selection?.sources[id - 1] ?? id - 1
            let state = evidence.machine(at: raw)
            guard index > 0 else { return (nil, state, nil) }
            let slot = trace.edges[index - 1]
            if slot == 0 {
                guard path[index - 1] == id,
                      EngineGraphs.implicitStep(at: index - 1, pathCount: trace.path.count, loopCount: trace.loop.count)
                else { throw SettleCheckError.noWitness }
                return (nil, state, nil)
            }
            let from = path[index - 1]
            guard EngineGraphs.connects(slot, from: from, to: id, in: graph) else { throw SettleCheckError.noWitness }
            if let selection {
                let position = selection.slots[slot - 1]
                guard evidence.sources[selection.sources[from - 1]].turns.contains(position),
                      let move = evidence.move(at: position), move.target == raw else { throw SettleCheckError.noWitness }
                return (move.action, state, evidence.receipt(at: position))
            }
            guard let rows = evidence.rows, turns[slot - 1] != -2 else { throw SettleCheckError.noWitness }
            return (rows.actions[slot - 1], state, rows.receipts[slot])
        }
    }
}

/// The checker's liveness search could not decide the claim: a defect of SwiftTLA.
enum SettleCheckError: Error {
    case incomplete
    case noWitness
    case unavailable(TemporalDiagnosticReason)
}

extension InsideRun: TerminatingAlgorithm {}
extension InsideRun.Configuration: StepBoundedConfiguration {}
