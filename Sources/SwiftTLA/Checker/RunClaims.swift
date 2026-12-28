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
        try _checkSettling(from: starts, maximumStates: maximumStates, rows: .init())
    }

    package static func _checkSettling(from starts: [Self], maximumStates: Int,
                                       rows: RunObservations<Self>) throws -> _SettleVerdict<Self> {
        // A model with an input runs from its start too, when its actor is made, even if no input is ever taken.
        guard try declaresInput(starts) else { return .takesNoInput }
        guard maximumStates > 0 else { return .stateLimitReached }
        let permitted = try starts.filter { try rows.holds($0) }
        guard !permitted.isEmpty else { return .settles(longestRun: 0) }
        let run = try ComposedCheck(RunScope(starts: permitted, rows: rows), budget: maximumStates)
        guard !run.side.incomplete else { return .noBound }
        guard run.goals?.searchedAll == true else { return .stateLimitReached }
        return try SettlingGraph(run).verdict()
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
        try _serviceAnswerMayChangeNothing(from: starts, maximumStates: maximumStates, rows: .init())
    }

    package static func _serviceAnswerMayChangeNothing(
        from starts: [Self], maximumStates: Int, rows: RunObservations<Self>) throws -> Bool? {
        if rows.stutters { return true }
        guard !starts.isEmpty else { return false }
        guard maximumStates > 0 else { return nil }
        var collector = try CheckerRun(concreteLimit: maximumStates)
        var states: [Self] = []
        var index: [Snapshot: Int] = [:]
        func admit(_ state: Self) throws {
            _ = try collector.admit(state, key: state.snapshot, states: &states, index: &index)
        }
        // Every raw arrival is in this scope, even when the primary search
        // excluded it or retained a different VIEW representative.
        do {
            let end = try CheckerRun.collect(starts, ask: { try collector.ask($0) }, initial: { start in
                try admit(start)
                return nil
            }, expand: { source, probe in
                guard !probe, states.indices.contains(source) else { throw ExplorationError.configurationMismatch }
                guard let row = try rows.row(from: states[source], stopAtStutter: true), !rows.stutters else {
                    throw ServiceScan.stop
                }
                for move in row.moves { try admit(move.next) }
                return try collector.ask(.expanded(stoppedWithMoves: false, stoppedWithout: false))
            })
            if case .finished(.exhausted) = end { return false }
            return nil
        } catch ServiceScan.stop {
            return rows.stutters ? true : nil
        } catch ExplorationError.stateLimitExceeded {
            return nil
        }
    }
}

private enum ServiceScan: Error { case stop }

/// A turn's real action and its fairness number. An outside input has no fairness number.
private struct RunMove<Action: Hashable>: Equatable {
    let action: Action
    let turn: Int?
}

/// The actor accepts an input only at a quiet boundary.
private struct RunScope<Machine: LiveMachine>: ComposedSide {
    typealias State = Machine
    typealias Claim = Int
    typealias Key = Machine.Snapshot
    typealias Move = RunMove<Machine.Action>
    let starts: [Machine]
    let rows: RunObservations<Machine>
    var turns: [Int: Int] = [:]
    var turnCounts: [Int] = []
    var leavesScope = false
    var incomplete = false

    func key(of state: State, atLevel _: Int) -> State.Snapshot { state.snapshot }
    func same(_ one: State, _ other: State) -> Bool { one.snapshot == other.snapshot }
    func constraintHolds(at _: State) -> Bool { true }
    func permitted(from _: State, to _: State) -> Bool { true }
    func stopped(_: State, hasMove _: Bool) -> Bool { false }
    var invariants: [Int] { [] }
    var goals: [Int] { [] }
    func broken(at _: State, atLevel _: Int) -> [Int] { [] }
    func met(at _: State) -> Set<Int> { [] }

    func moves(from state: Machine) throws -> [(move: Move, to: Machine)] {
        var copy = self
        return try copy.expand(from: state)
    }

    mutating func expand(from state: Machine) throws -> [(move: Move, to: Machine)] {
        if incomplete { return [] }
        guard let row = try rows.row(from: state) else {
            incomplete = true
            return []
        }
        let scheduled = state as? any ScheduledSystem
        let layout = scheduled?.layout
        let elsewhere = layout?.exempt ?? Machine._liveLinkedRunners.reduce(into: Set<Int>()) { $0.formUnion($1) }
        // A plain model numbers each member by its position among the turn candidates, including refused ones.
        // The system scheduler supplies the inside number, including deliveries, live copies and nested runners.
        let candidates = scheduled == nil ? try state.actionCandidates().filter { !Machine._isInput($0) } : []
        let memberSlots = Dictionary(candidates.enumerated().map { ($0.element, $0.offset + 1) },
                                     uniquingKeysWith: { first, _ in first })
        turnCounts.append(layout?.count ?? candidates.count)
        var ordered: [(slot: Int, move: Move, to: Machine)] = []
        var ownBusy = false
        for (slot, occurrence) in row.moves.enumerated() {
            let action = occurrence.action
            let next = occurrence.next
            let step: Int?
            if scheduled != nil {
                step = occurrence.inside
            } else if Machine._isInput(action) {
                step = nil
            } else {
                if Machine.hasProcess, try !state._hasUnfinishedProcess { continue }
                guard let member = memberSlots[action] else { throw SettleCheckError.noWitness }
                step = member
            }
            let changed = next.snapshot != state.snapshot
            if let step {
                guard SystemScheduling.isMove(changed: changed, said: try occurrence.said) else { continue }
                let number = turns[step] ?? turns.count
                turns[step] = number
                ordered.append((slot, Move(action: action, turn: number), next))
                if !elsewhere.contains(step) { ownBusy = true }
            } else if changed {
                ordered.append((slot, Move(action: action, turn: nil), next))
            }
        }
        // The system scheduler emits an input only at a quiet boundary. An authored input may be
        // evaluated while a process runs, but it does not start the actor's next run there.
        // Keep physical order, including an input before an exempt linked turn. Constraints are
        // evaluated after busy detection. An excluded own turn must still block the input.
        var admitted: [(move: Move, to: Machine)] = []
        for edge in ordered {
            if ownBusy && edge.move.turn == nil { continue }
            let allowed: Bool
            if !Machine.hasActionConstraint {
                allowed = true
            } else if let seen = row.moves[edge.slot].actionPermitted {
                allowed = seen
            } else {
                // A supplemental source has no admission observation in the primary scope.
                allowed = try state.satisfiesActionConstraint(to: edge.to)
            }
            guard allowed, try rows.holds(edge.to) else {
                if edge.move.turn != nil { leavesScope = true }
                continue
            }
            admitted.append((edge.move, edge.to))
        }
        return admitted
    }
}

private struct SettlingGraph<Machine: LiveMachine> {
    private let run: ComposedCheck<RunScope<Machine>>
    var machines: [Machine] { run.stored }
    let enabled: [Set<Int>]

    init(_ run: ComposedCheck<RunScope<Machine>>) throws {
        self.run = run
        let graph = run.exploredGraph
        guard graph.count == run.stored.count, graph.targets.count == run.moves.count,
              graph.count == run.side.turnCounts.count else { throw SettleCheckError.noWitness }
        enabled = run.stored.indices.map { state in
            Set((graph.offsets[state]..<graph.offsets[state + 1]).compactMap { run.moves[$0].turn })
        }
    }

    /// The verdict on the explored states. The claim is "always eventually idle" over the inside steps alone, from
    /// every reached state (a point where the app stops sending), with each turn weakly fair, as the run's round robin
    /// keeps it. The checker's own liveness search decides it and builds the cycle.
    func verdict() throws -> _SettleVerdict<Machine> {
        let states = Array(machines.indices)
        let graph = run.exploredGraph
        let counts = run.side.turnCounts
        let inputs = Set(run.moves.indices.filter { run.moves[$0].turn == nil })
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
        let liveness = TemporalGraphAdapter<Int, Int, Int>(
            graph: graph, actions: run.moves.map { $0.turn ?? -1 }, redirects: inputs,
            fairness: steady ? (0..<run.side.turns.count).map { (scope: $0, isStrong: false) } : [(scope: -1, isStrong: false)],
            matches: { turn, scope in scope == -1 || turn == scope }, changes: { _, _, _ in true },
            actionOrder: { $0 < $1 })
        let enabled = self.enabled
        let (analysis, trace) = try liveness.evaluate(.alwaysEventually { state, _ in enabled[state].isEmpty },
                                                     initialStates: states, renderScope: { "turn \($0)" })
        switch analysis.status {
        case .satisfied:
            let limit = SystemScheduling.maximumInsideSteps()
            switch try InsideRun.measure(graph: run.exploredGraph, keeping: run.moves.indices.map { !inputs.contains($0) }, limit: limit) {
            case .cycle: return .noBound
            case .pastGuard(let steps, let from):
                return .runsPastGuard(path: try path(to: from - 1), steps: steps, guard: limit)
            case .longest(let steps, _):
                return run.side.leavesScope ? .noBound : .settles(longestRun: steps)
            }
        case .violated:
            guard let first = trace.path.first, !trace.loop.isEmpty else { throw SettleCheckError.noWitness }
            let start = run.discoveryTrace(to: first)
            let witness = Trace(path: start.path + trace.path.dropFirst(), loop: trace.loop, edges: start.edges + trace.edges)
            let path = try run.steps(witness).map { (action: $0.move?.action, machine: $0.state) }
            return .runsForever(path: path, cycleStart: witness.path.count - 1)
        case .unavailable, .vacuous:
            // Every reached state starts a fair behavior (an idle state stutters), so neither can happen here.
            throw SettleCheckError.unavailable(analysis.reason)
        }
    }

    /// Reuse the exact input or turn that first reached the arrival, even for two actions with the same target.
    private func path(to state: Int) throws -> [(action: Machine.Action?, machine: Machine)] {
        try run.steps(run.path(to: state + 1)).map { (action: $0.move?.action, machine: $0.state) }
    }
}

/// The checker's liveness search could not decide the claim: a defect of SwiftTLA.
enum SettleCheckError: Error {
    case noWitness
    case unavailable(TemporalDiagnosticReason)
}
