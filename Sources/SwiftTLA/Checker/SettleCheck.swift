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
        // A model with an input runs from its start too, when its actor is made, even if no input is ever taken.
        guard try declaresInput(starts) else { return .takesNoInput }
        guard maximumStates > 0 else { return .stateLimitReached }
        let permitted = try starts.filter { try $0.satisfiesStateConstraint() }
        guard !permitted.isEmpty else { return .settles(longestRun: 0) }
        let run = try ComposedCheck(ActorSide(starts: permitted), budget: maximumStates)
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
        guard !starts.isEmpty else { return false }
        guard maximumStates > 0 else { return nil }
        let run = try ComposedCheck(ServiceSide(starts: starts), budget: maximumStates)
        if run.side.replies.stutters { return true }
        return run.goals?.searchedAll == true ? false : nil
    }
}

/// A service reads its answer inside the turn's visitor. Test the returned snapshot and outputs at that same
/// candidate before the graph coalesces equal states, even where an input and a turn have the same endpoints.
package final class ServiceReplyEvidence: Sendable, Equatable {
    package init() {}
    package static func == (one: ServiceReplyEvidence, other: ServiceReplyEvidence) -> Bool { one === other }

    private let covered = Locked(false)
    package func complete() { covered.withLock { $0 = true } }
    package var answer: Bool? { covered.withLock { $0 } ? stutters : nil }

    private let found = Locked(false)
    package var stutters: Bool { found.withLock { $0 } }

    func visit<Machine: StateMachine>(
        _ machine: Machine, checking context: inout CheckingContext<Machine.CheckingRegisters>,
        _ emit: (Machine.Action, Machine) throws -> Bool,
        onEvaluationFailure: (Machine.Action, NativeMachineEvaluationError) throws -> Bool
    ) throws -> Bool {
        let read = Locked<ServiceReads.Attempt?>(nil)
        return try ServiceReads.$current.withValue(read) {
            try machine.visitValidationOutcomes(checking: &context, { action, next in
                let answered = read.withLock { attempt in
                    defer { attempt = nil }
                    return attempt?.isCurrent == true
                }
                if answered, next.snapshot == machine.snapshot, try saysNothing(next) {
                    found.withLock { $0 = true }
                }
                return try emit(action, next)
            }, onEvaluationFailure: { action, reason in
                read.withLock { $0 = nil }
                return try onEvaluationFailure(action, reason)
            })
        }
    }
}

/// A model of its own keeps its requests on the arrival. Reading the requests does not take the step again.
private func saysNothing(_ machine: some StateMachine) throws -> Bool {
    if let member = machine as? any SystemMemberMachine { return try member._systemStep().requests.isEmpty }
    return try machine.describeEffects(arrivingAt: machine.snapshot).isEmpty
}

private protocol RunSide: ComposedSide where State: LiveMachine, Key == State.Snapshot, Claim == Int {}

extension RunSide {
    func key(of state: State, atLevel _: Int) -> State.Snapshot { state.snapshot }
    func same(_ one: State, _ other: State) -> Bool { one.snapshot == other.snapshot }
    func constraintHolds(at _: State) -> Bool { true }
    func permitted(from _: State, to _: State) -> Bool { true }
    func stopped(_: State, hasMove _: Bool) -> Bool { false }
    var invariants: [Int] { [] }
    var goals: [Int] { [] }
    func broken(at _: State, atLevel _: Int) -> [Int] { [] }
    func met(at _: State) -> Set<Int> { [] }
}

/// The same concrete visitor on a service graph the ordinary check could not cover. The Checker owns admission,
/// order and the budget. A changing reply is not enough to decide until the concrete search finishes.
private struct ServiceSide<Machine: LiveMachine>: RunSide {
    typealias State = Machine
    typealias Claim = Int
    typealias Key = Machine.Snapshot
    typealias Move = Machine.Action
    let starts: [Machine]
    let replies = ServiceReplyEvidence()
    func moves(from state: Machine) throws -> [(move: Machine.Action, to: Machine)] {
        var row: [(move: Machine.Action, to: Machine)] = []
        var context = CheckingContext(registers: try state.initialCheckingRegisters())
        _ = try replies.visit(state, checking: &context, { action, next in
            row.append((action, next))
            return true
        }, onEvaluationFailure: { action, error in throw MachineActionEvaluationFailure(action: action, reason: error) })
        return row
    }
}

/// A turn's real action and its fairness number. An outside input has no fairness number.
private struct RunMove<Action: Hashable>: Equatable {
    let action: Action
    let turn: Int?
}

/// The running actor's scheduling graph. The Checker owns the queue, identity, admission, levels, budget and
/// discovery paths. A row is visited once, including idle inputs, effect batches and linked members' exempt turns.
private struct ActorSide<Machine: LiveMachine>: RunSide {
    typealias State = Machine
    typealias Claim = Int
    typealias Key = Machine.Snapshot
    typealias Move = RunMove<Machine.Action>
    let starts: [Machine]
    var turns: [Int: Int] = [:]
    var turnCounts: [Int] = []
    var leavesScope = false

    func moves(from state: Machine) throws -> [(move: Move, to: Machine)] {
        var copy = self
        return try copy.expand(from: state)
    }

    mutating func expand(from state: Machine) throws -> [(move: Move, to: Machine)] {
        let scheduled = state as? any ScheduledSystem
        let layout = scheduled?.layout
        let elsewhere = layout?.exempt ?? Machine._liveLinkedRunners.reduce(into: Set<Int>()) { $0.formUnion($1) }
        var context = CheckingContext(registers: try state.initialCheckingRegisters())
        let turn = Locked<(Int?, Bool)>((nil, false))
        if scheduled != nil {
            context.linkedStepRecorder = { step, outputs in
                let said = !outputs.isEmpty
                turn.withLock { $0 = (step, said) }
            }
        }
        // A plain model numbers each member by its position among the turn candidates, including refused ones.
        // The system scheduler supplies the inside number, including deliveries, live copies and nested runners.
        let candidates = scheduled == nil ? try state.actionCandidates().filter { !Machine._isInput($0) } : []
        let memberSlots = Dictionary(candidates.enumerated().map { ($0.element, $0.offset + 1) },
                                     uniquingKeysWith: { first, _ in first })
        turnCounts.append(layout?.count ?? candidates.count)
        var inside: [(move: Move, to: Machine)] = []
        var inputs: [(move: Move, to: Machine)] = []
        var ownBusy = false
        _ = try state.visitSuccessors(checking: &context) { action, next in
            let step: Int?
            let said: Bool
            if scheduled != nil {
                (step, said) = turn.withLock { $0 }
            } else if Machine._isInput(action) {
                (step, said) = (nil, false)
            } else {
                // Once all processes finish, the checker's closing stutter keeps the last turn's
                // requests in the snapshot. No live turn runs there to send those requests again.
                if Machine.hasProcess, try !state._hasUnfinishedProcess { return true }
                guard let member = memberSlots[action] else { throw SettleCheckError.noWitness }
                step = member
                said = try !saysNothing(next)
            }
            let changed = next.snapshot != state.snapshot
            if let step {
                guard SystemScheduling.isMove(changed: changed, said: said) else { return true }
                let number = turns[step] ?? turns.count
                turns[step] = number
                inside.append((Move(action: action, turn: number), next))
                if !elsewhere.contains(step) { ownBusy = true }
            } else if changed {
                inputs.append((Move(action: action, turn: nil), next))
            }
            return true
        }
        // The system scheduler emits an input only at a quiet boundary. An authored input may be
        // evaluated while a process runs, but it does not start the actor's next run there.
        let accepted = ownBusy ? inside : inside + inputs
        let row = try accepted.filter { edge in
            guard try state.satisfiesActionConstraint(to: edge.to, checking: &context),
                  try edge.to.satisfiesStateConstraint() else {
                if edge.move.turn != nil { leavesScope = true }
                return false
            }
            return true
        }
        return row
    }
}

private struct SettlingGraph<Machine: LiveMachine> {
    private let run: ComposedCheck<ActorSide<Machine>>
    var machines: [Machine] { run.stored }
    private func edges(from state: Int) -> [Edge] {
        let graph = run.exploredGraph
        return (graph.offsets[state]..<graph.offsets[state + 1]).map { index in
            Edge(target: graph.targets[index] - 1, turn: run.moves[index].turn, action: run.moves[index].action)
        }
    }
    let enabled: [Set<Int>]
    let turnCounts: [Int]

    private struct Edge {
        let target: Int
        let turn: Int?
        let action: Machine.Action
    }

    init(_ run: ComposedCheck<ActorSide<Machine>>) throws {
        self.run = run
        turnCounts = run.side.turnCounts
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
        var transitions: [Int: [GraphEdge<Int, Int>]] = [:]
        for state in states {
            transitions[state] = edges(from: state).compactMap { edge in
                edge.turn.map { GraphEdge(source: state, action: $0, target: edge.target) }
            }
        }
        // A turn that runs counts as progress even when it changes no field: the run takes it again and again. While
        // the turns keep their places, each is weakly fair; once their number changes during a run, the run only
        // keeps taking some turn, so the one condition is "an inside step can run". An input that changes the number
        // starts a new run, which starts the round robin again.
        let steady = transitions.values.joined().allSatisfy { turnCounts[$0.source] == turnCounts[$0.target] }
        let liveness = TemporalGraphAdapter<Int, Int, Int>(
            states: Set(states), transitions: transitions,
            fairness: steady ? (0..<run.side.turns.count).map { (scope: $0, isStrong: false) } : [(scope: -1, isStrong: false)],
            matches: { turn, scope in scope == -1 || turn == scope }, changes: { _, _, _ in true },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let enabled = self.enabled
        let analysis = try liveness.analyze(.alwaysEventually { state, _ in enabled[state].isEmpty },
                                            initialStates: states, renderScope: { "turn \($0)" })
        switch analysis.status {
        case .satisfied:
            // A cycle the round robin leaves still has no bound the check can give.
            let graph = NumberedGraph(successors: states.map { state in
                edges(from: state).compactMap { $0.turn != nil ? NodeID($0.target) : nil }
            })
            let parts = try graph.stronglyConnectedComponents()
            let cyclic = parts.count < machines.count || transitions.values.joined().contains { $0.source == $0.target }
            guard !cyclic else { return .noBound }
            let (longest, from) = longestRun(finishing: parts)
            let limit = SystemScheduling.maximumInsideSteps()
            guard longest <= limit else { return .runsPastGuard(path: try path(to: from), steps: longest, guard: limit) }
            return run.side.leavesScope ? .noBound : .settles(longestRun: longest)
        case .violated:
            guard let lasso = analysis.witness, let first = lasso.prefix.first else { throw SettleCheckError.noWitness }
            var path = try self.path(to: first)
            var source = first
            let targets = lasso.prefix.dropFirst() + lasso.cycle.dropFirst()
            for (target, turn) in zip(targets, lasso.prefixActions + lasso.cycleActions) {
                guard let turn, let edge = edges(from: source).first(where: { $0.turn == turn && $0.target == target })
                else { throw SettleCheckError.noWitness }
                path.append((action: edge.action, machine: machines[target]))
                source = target
            }
            return .runsForever(path: path, cycleStart: path.count - lasso.cycle.count)
        case .unavailable, .vacuous:
            // Every reached state starts a fair behavior (an idle state stutters), so neither can happen here.
            throw SettleCheckError.unavailable(analysis.reason)
        }
    }

    /// The most inside steps in a row from any state, on a graph of inside steps with no cycle. Tarjan's algorithm
    /// finishes a component after every component its edges lead to, so one pass in finishing order has every
    /// successor's length ready.
    /// The run's length, and the first state it starts from.
    private func longestRun(finishing parts: Partition) -> (steps: Int, from: Int) {
        var length = [Int](repeating: 0, count: machines.count)
        for component in 0..<parts.count {
            for state in parts.members(of: component).map(\.index) {
                for edge in edges(from: state) where edge.turn != nil {
                    length[state] = max(length[state], length[edge.target] + 1)
                }
            }
        }
        let longest = length.max() ?? 0
        return (longest, length.firstIndex(of: longest) ?? 0)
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
