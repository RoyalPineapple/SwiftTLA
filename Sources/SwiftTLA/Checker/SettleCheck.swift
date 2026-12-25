// The built-in claim "every input leads to idle": after any input, and after the start, the model's inside steps stop.
//
// A `send` (and every run of a `MachineActor`) takes its input, then inside steps, one at a time, until none can run
// (`MachineRun.run`). A model whose inside steps can go on forever never gives `send` back. This check walks the
// states the running model reaches, with the run's own entries: inside steps through `MachineRun.moves`, the
// steps `MachineRun` takes, and inputs only where the model's own actor would take one, when none of its inside steps
// can run. It looks for a cycle of inside steps that the run could follow for ever. Like every claim, it holds within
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
        var search = SettleSearch<Self>()
        guard try search.explore(starts, maximumStates: maximumStates) else { return .stateLimitReached }
        let verdict = try search.verdict()
        // A run that leaves the constraints may go on for ever where the check did not look.
        if search.leavesScope, case .settles = verdict { return .noBound }
        return verdict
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
    /// Whether some inside step reads a service's answer that leaves the model as it was. The checker's weak fairness
    /// counts only a step that changes something, so it takes such an answer as no step and assumes a later one that
    /// changes something: a reply that keeps saying no. Nil when the search passed `maximumStates`.
    @_documentation(visibility: internal)
    public static func _serviceAnswerMayChangeNothing(from starts: [Self], maximumStates: Int) throws -> Bool? {
        var seen = Set(starts.map(\.snapshot)), queue = starts
        while let machine = queue.popLast() {
            for step in 1..<MachineRun<Self>.insideStepCount(of: machine) + 1 {
                let read = Locked(false)
                let members = try ServiceReads.$current.withValue(read) { try machine._liveMemberOutcomes(step) }
                if read.withLock({ $0 }), members.joined().contains(where: {
                    $0.machine.snapshot == machine.snapshot && $0.requests.isEmpty
                }) { return true }
            }
            for (_, successor) in try machine.successors() where seen.insert(successor.snapshot).inserted {
                guard seen.count <= maximumStates else { return nil }
                queue.append(successor)
            }
        }
        return false
    }
}

/// The states the running model reaches, with the run's inside steps and the inputs its own actor takes.
struct SettleSearch<Machine: LiveMachine> {
    /// One edge of the search: to a state, by an inside step (its turn) or by an input.
    struct Edge {
        let target: Int
        /// The turn that took the step, numbered by `turns`; nil for an input.
        let turn: Int?
    }

    private(set) var machines: [Machine] = []
    private var numbers: [Machine.Snapshot: Int] = [:]
    /// For each state, its edges, inside steps first.
    private var edges: [[Edge]] = []
    /// For each state, the turns that can run there.
    private var enabled: [Set<Int>] = []
    /// For each state but a start, the state and edge the search reached it by first.
    private var parent: [(state: Int, edge: Int)?] = []
    /// Each turn of each member, as (inside step number, member), numbered in the order the search met them.
    private var turns: [SettleTurn: Int] = [:]
    /// Whether an inside step leaves the constraints: a run then goes on outside the checked scope.
    private(set) var leavesScope = false
    /// For each state, how many turns it has.
    private var turnCounts: [Int] = []

    /// Explores every state the running model reaches from `starts`. False when there are more than `maximumStates`.
    mutating func explore(_ starts: [Machine], maximumStates: Int) throws -> Bool {
        for start in starts where try numbers[start.snapshot] == nil && start.satisfiesStateConstraint() {
            add(start, from: nil)
        }
        var next = 0
        while next < machines.count {
            guard machines.count <= maximumStates else { return false }
            let machine = machines[next]
            defer { next += 1 }
            var context = CheckingContext(registers: try machine.initialCheckingRegisters())
            /// Whether `successor` is inside the constraints, as the check's own search decides it.
            func admitted(_ successor: Machine) throws -> Bool {
                try machine.satisfiesActionConstraint(to: successor, checking: &context) && successor.satisfiesStateConstraint()
            }
            // The steps another actor takes, or that answer the model's own requests, do not keep its actor busy, as the
            // system machine decides it.
            let elsewhere = (machine as? any ScheduledSystem)?.layout.exempt
                ?? Machine._liveLinkedRunners.reduce(into: Set<Int>()) { $0.formUnion($1) }
            var inside: Set<Machine.Snapshot> = []
            var ownBusy = false
            var count = 0
            for step in 1..<MachineRun<Machine>.insideStepCount(of: machine) + 1 {
                let members = try MachineRun<Machine>.moves(of: machine, step: step)
                count += members.count
                for (member, outcomes) in members.enumerated() where !outcomes.isEmpty {
                    let turn = number(of: SettleTurn(step: step, member: member))
                    if !elsewhere.contains(step) { ownBusy = true }
                    for outcome in outcomes {
                        inside.insert(outcome.machine.snapshot)
                        // A step outside the constraints is outside the check: the turn counts as enabled only where
                        // it has a step inside them, so a state whose only steps leave is no cycle of its own.
                        guard try admitted(outcome.machine) else {
                            leavesScope = true
                            continue
                        }
                        enabled[next].insert(turn)
                        connect(next, to: outcome.machine, turn: turn)
                    }
                }
            }
            turnCounts.append(count)
            // Every other step of the checker's is an input, or a step a linked member's actor takes. A step back to
            // the same state is a turn that is no step (`SystemScheduling.isMove`), or an input that changes nothing:
            // neither starts a run.
            let inputs = try machine.successors().map(\.machine)
                .filter { !inside.contains($0.snapshot) && $0.snapshot != machine.snapshot }
            // The model's actor takes an input only between two runs: when none of its own inside steps can run.
            guard !ownBusy else { continue }
            // An input outside the constraints is outside the check, as for every claim.
            for successor in inputs {
                if try admitted(successor) { connect(next, to: successor, turn: nil) }
            }
        }
        return machines.count <= maximumStates
    }

    private mutating func number(of turn: SettleTurn) -> Int {
        if let known = turns[turn] { return known }
        turns[turn] = turns.count
        return turns.count - 1
    }

    @discardableResult
    private mutating func add(_ machine: Machine, from source: (state: Int, edge: Int)?) -> Int {
        if let known = numbers[machine.snapshot] { return known }
        numbers[machine.snapshot] = machines.count
        machines.append(machine)
        edges.append([])
        enabled.append([])
        parent.append(source)
        return machines.count - 1
    }

    private mutating func connect(_ state: Int, to machine: Machine, turn: Int?) {
        let target = add(machine, from: (state: state, edge: edges[state].count))
        edges[state].append(Edge(target: target, turn: turn))
    }

    /// The verdict on the explored states. The claim is "always eventually idle" over the inside steps alone, from
    /// every reached state (a point where the app stops sending), with each turn weakly fair, as the run's round robin
    /// keeps it. The checker's own liveness search decides it and builds the cycle.
    func verdict() throws -> _SettleVerdict<Machine> {
        let states = Array(machines.indices)
        var transitions: [Int: [GraphEdge<Int, Int>]] = [:]
        for state in states {
            transitions[state] = edges[state].compactMap { edge in
                edge.turn.map { GraphEdge(source: state, action: $0, target: edge.target) }
            }
        }
        // A turn that runs counts as progress even when it changes no field: the run takes it again and again. While
        // the turns keep their places, each is weakly fair; once their number changes during a run, the run only
        // keeps taking some turn, so the one condition is "an inside step can run". An input that changes the number
        // starts a new run, which starts the round robin again.
        let steady = transitions.values.joined().allSatisfy { turnCounts[$0.source] == turnCounts[$0.target] }
        let liveness = LivenessChecker<Int, Int, Int>(
            states: Set(states), transitions: transitions,
            fairness: steady ? (0..<turns.count).map { (scope: $0, isStrong: false) } : [(scope: -1, isStrong: false)],
            matches: { turn, scope in scope == -1 || turn == scope }, changes: { _, _, _ in true },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let enabled = self.enabled
        let analysis = try liveness.analyze(.alwaysEventually { state, _ in enabled[state].isEmpty },
                                            initialStates: states, renderScope: { "turn \($0)" })
        switch analysis.status {
        case .satisfied:
            // A cycle the round robin leaves still has no bound the check can give.
            let graph = NumberedGraph(successors: edges.map { $0.filter { $0.turn != nil }.map { NodeID($0.target) } })
            let parts = try graph.stronglyConnectedComponents()
            let cyclic = parts.count < machines.count || transitions.values.joined().contains { $0.source == $0.target }
            guard !cyclic else { return .noBound }
            let (longest, from) = longestRun(finishing: parts)
            let limit = SystemScheduling.maximumInsideSteps()
            guard longest <= limit else { return .runsPastGuard(path: try path(to: from), steps: longest, guard: limit) }
            return .settles(longestRun: longest)
        case .violated:
            guard let lasso = analysis.witness, let first = lasso.prefix.first else { throw SettleCheckError.noWitness }
            var path = try self.path(to: first)
            var from = first
            for state in lasso.prefix.dropFirst() + lasso.cycle.dropFirst() {
                path.append((action: try action(from: from, to: state), machine: machines[state]))
                from = state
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
                for edge in edges[state] where edge.turn != nil { length[state] = max(length[state], length[edge.target] + 1) }
            }
        }
        let longest = length.max() ?? 0
        return (longest, length.firstIndex(of: longest) ?? 0)
    }

    /// The search's own path from a start to `state`: its first entry the start, with no action.
    private func path(to state: Int) throws -> [(action: Machine.Action?, machine: Machine)] {
        var reversed: [(action: Machine.Action?, machine: Machine)] = []
        var current = state
        while let (from, edge) = parent[current] {
            reversed.append((action: try action(from: from, to: edges[from][edge].target), machine: machines[current]))
            current = from
        }
        reversed.append((action: nil, machine: machines[current]))
        return reversed.reversed()
    }

    /// The action of the checker's that takes `source` to `target`, for the trace: nil when it has none.
    private func action(from source: Int, to target: Int) throws -> Machine.Action? {
        let snapshot = machines[target].snapshot
        return try machines[source].successors().first { $0.machine.snapshot == snapshot }?.action
    }
}

/// The checker's liveness search could not decide the claim: a defect of SwiftTLA.
enum SettleCheckError: Error {
    case noWitness
    case unavailable(TemporalDiagnosticReason)
}

/// One turn of one member: an inside step of the run, as `MachineRun` takes it.
struct SettleTurn: Hashable {
    let step: Int
    let member: Int
}
