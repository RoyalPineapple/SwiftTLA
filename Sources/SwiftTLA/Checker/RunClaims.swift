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
@_documentation(visibility: internal)
public enum _SettleVerdict<Machine: LiveMachine> {
    /// Every run stops. `longestRun` is the most inside steps any run takes after its input, or after the start.
    case settles(longestRun: Int)
    /// From the start, the steps of `path` (its first entry a starting state, with no action) reach a state from which
    /// the inside steps after `cycleStart` repeat for ever: the last entry is the state at `cycleStart` again. An
    /// action is nil for a starting state; an inside step names the action the checker gives the same step, or nil
    /// when it has none.
    case runsForever(path: [(action: Machine.Action?, machine: Machine)], cycleStart: Int)
    /// Every run stops, but from the last state of `path` one run can take `steps` inside steps: more than the guard
    /// a running application's model stops at (`SystemScheduling.maximumInsideSteps`), `guard`.
    case runsPastGuard(path: [(action: Machine.Action?, machine: Machine)], steps: Int, guard: Int)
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
    @_documentation(visibility: internal)
    public static func _checkSettling(from starts: [Self], maximumStates: Int) throws -> _SettleVerdict<Self> {
        var evidence = RunEvidence<Self>()
        return try _checkSettling(from: starts, maximumStates: maximumStates, evidence: &evidence)
    }

    package static func _checkSettling(from starts: [Self], maximumStates: Int,
                                       evidence: inout RunEvidence<Self>) throws -> _SettleVerdict<Self> {
        // A model with an input runs from its start too, when its actor is made, even if no input is ever taken.
        guard try declaresInput(starts) else { return .takesNoInput }
        guard maximumStates > 0 else { return .stateLimitReached }
        let permitted = try starts.filter { try evidence.holds($0) }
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
    private static func declaresInput(_ starts: [Self]) throws -> Bool {
        if let system = Self.self as? any ScheduledSystem.Type { return system.declaresInput }
        func accepts<Running: ActorMachine>(_ machine: Running) throws -> Bool {
            try machine.actionCandidates().contains { try machine._acceptsArguments($0) }
        }
        for start in starts {
            guard let running = start as? any ActorMachine else { return false }
            if try accepts(running) { return true }
        }
        return false
    }
}

extension LiveMachine {
    /// With a reduced graph or an early stop there may be concrete sources the ordinary check did not expand.
    /// The service question covers all concrete moves, including those outside the model's constraints.
    @_documentation(visibility: internal)
    public static func _serviceAnswerMayChangeNothing(from starts: [Self], maximumStates: Int) throws -> Bool? {
        var evidence = RunEvidence<Self>()
        return try CheckerRun.service(from: starts, maximumStates: maximumStates, evidence: &evidence)
    }
}

/// A turn's real action and its fairness number. An outside input has no fairness number.
struct RunMove<Action: Hashable>: Equatable {
    let action: Action
    let turn: Int?
}

struct SettlingGraph<Machine: LiveMachine> {
    let graph: StateGraph
    let columns: CheckedColumns<Machine, RunMove<Machine.Action>>
    let discovery: Discovery
    let counts: [Int]
    let turnCount: Int
    let leavesScope: Bool

    /// The verdict on the explored states. The claim is "always eventually idle" over the inside steps alone, from
    /// every reached state (a point where the app stops sending), with each turn weakly fair, as the run's round robin
    /// keeps it. The checker's own liveness search decides it and builds the cycle.
    func verdict() throws -> _SettleVerdict<Machine> {
        let states = Array(columns.states.indices)
        guard counts.count == states.count else { throw SettleCheckError.noWitness }
        let inputs = Set(columns.moves.indices.filter { columns.moves[$0].turn == nil })
        // A turn that runs counts as progress even when it changes no field: the run takes it again and again. While
        // the turns keep their places, each is weakly fair; once their number changes during a run, the run only
        // keeps taking some turn, so the one condition is "an inside step can run". An input that changes the number
        // starts a new run, which starts the round robin again.
        let steady = states.allSatisfy { source in
            (graph.offsets[source]..<graph.offsets[source + 1]).allSatisfy { slot in
                inputs.contains(slot) || counts[source] == counts[graph.targets[slot] - 1]
            }
        }
        // The adapter masks outside inputs from this claim. Trace.edges still addresses
        // physical slots of the complete row, including parallel equal turns.
        let turns = columns.moves.map { $0.turn ?? -1 }
        let liveness = TemporalGraphAdapter<Int, Int, Int>(
            graph: graph, actions: turns, redirects: inputs,
            fairness: steady ? (0..<turnCount).map { (scope: $0, isStrong: false) } : [(scope: -1, isStrong: false)],
            takes: { slot, _, scope in scope == -1 || turns[slot] == scope },
            actionOrder: { $0 < $1 })
        let idle = states.map { state in
            (graph.offsets[state]..<graph.offsets[state + 1]).allSatisfy(inputs.contains)
        }
        let (analysis, trace) = try liveness.evaluate(.alwaysEventually { state, _ in idle[state] },
                                                     initialStates: states, renderScope: { "turn \($0)" })
        switch analysis.status {
        case .satisfied:
            let limit = SystemScheduling.maximumInsideSteps()
            switch try InsideRun.measure(graph: graph, keeping: columns.moves.indices.map { !inputs.contains($0) }, limit: limit) {
            case .cycle: return .noBound
            case .pastGuard(let steps, let from):
                return .runsPastGuard(path: try self.steps(prefix(to: from - 1)), steps: steps, guard: limit)
            case .longest(let steps, _):
                return leavesScope ? .noBound : .settles(longestRun: steps)
            }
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

    private func steps(_ trace: Trace) throws -> [(action: Machine.Action?, machine: Machine)] {
        let path = trace.path + trace.loop
        guard let first = trace.path.first, graph.initial.contains(first), path.count == trace.edges.count + 1,
              trace.loop.isEmpty || trace.loop.last == trace.path.last else { throw SettleCheckError.noWitness }
        return try path.enumerated().map { index, id in
            guard id > 0, id <= columns.states.count else { throw SettleCheckError.noWitness }
            let state = columns.states[id - 1]
            guard index > 0 else { return (nil, state) }
            let slot = trace.edges[index - 1]
            if slot == 0 {
                guard path[index - 1] == id,
                      EngineGraphs.implicitStep(at: index - 1, pathCount: trace.path.count, loopCount: trace.loop.count)
                else { throw SettleCheckError.noWitness }
                return (nil, state)
            }
            let step = try columns.receipt(slot, from: path[index - 1], to: id, in: graph)
            return (step.move.action, state)
        }
    }
}

/// The checker's liveness search could not decide the claim: a defect of SwiftTLA.
enum SettleCheckError: Error {
    case incomplete
    case noWitness
    case unavailable(TemporalDiagnosticReason)
}
