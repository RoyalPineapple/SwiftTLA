// The composed Checker's outer edge, run in the library: it feeds `Checker` (Sources/EngineModels) a model's states
// and answers. `#check` does not call it yet.

struct ComposedRefusal: Error, CustomStringConvertible {
    let action: String
    var description: String { "the composed Checker refused \(action)" }
}

/// What the composed Checker's outer edge asks of a model: its starts, each state's moves, and its claims at a state.
/// `CompositionSide` reads the author's struct; `MachineSide` (scaffolding) reads the generated `StateMachine`.
package protocol ComposedSide {
    associatedtype State
    associatedtype Key: Hashable
    associatedtype Move
    associatedtype Claim: Hashable

    var starts: [State] { get }
    /// The state's identity at a level: two arrivals with the same key are one state.
    func key(of state: State, atLevel level: Int) throws -> Key
    /// Whether two states are the same value. A view can give two values one key.
    func same(_ one: State, _ other: State) -> Bool
    /// Every move from the state, in the model's order.
    func moves(from state: State) throws -> [(move: Move, to: State)]
    /// Whether the check explores the state (`@Constraint`).
    func constraintHolds(at state: State) throws -> Bool
    /// Whether the check follows the move (`@ActionConstraint`).
    func permitted(from source: State, to target: State) throws -> Bool
    /// Whether the state is a stop the check reports: no move, and some process has not finished.
    func stopped(_ state: State, hasMove: Bool) throws -> Bool
    var invariants: [Claim] { get }
    var goals: [Claim] { get }
    /// The invariants the state breaks.
    func broken(at state: State, atLevel level: Int) throws -> [Claim]
    /// The goals the state meets.
    func met(at state: State) throws -> Set<Claim>

    var usesView: Bool { get }
    var shorterStops: Bool { get }
    var frozenFields: Int { get }
    func freezeFields(from source: State?, to target: State) throws -> (changed: FieldSet, containsGoal: FieldSet)
    /// The temporal claims, in the order the Checker numbers them.
    var temporalClaims: [Claim] { get }
    /// Checks the `always` parts of the temporal claims at an arrival the graph will not keep.
    mutating func probe(from source: State?, to arrival: State) throws
    /// The fairness promises over the finished graph, each move named by `moves`, in graph order.
    mutating func promises(over graph: StateGraph, states: [State], moves: [Move]) throws -> Fairness
    /// A temporal claim's parts over the finished graph.
    func claim(_ claim: Claim, over graph: StateGraph, states: [State]) throws -> TemporalClaim
}

extension ComposedSide {
    package var usesView: Bool { false }
    package var shorterStops: Bool { false }
    package var frozenFields: Int { 0 }
    package func freezeFields(from source: State?, to target: State) throws -> (changed: FieldSet, containsGoal: FieldSet) {
        (FieldSet(members: []), FieldSet(members: []))
    }
    package var temporalClaims: [Claim] { [] }
    package mutating func probe(from source: State?, to arrival: State) throws {}
    package mutating func promises(over graph: StateGraph, states: [State], moves: [Move]) throws -> Fairness {
        Fairness(strong: [], takes: [], enabled: [])
    }
    package func claim(_ claim: Claim, over graph: StateGraph, states: [State]) throws -> TemporalClaim {
        throw ComposedRefusal(action: "a temporal claim of a model with none")
    }
}

/// The outer edge of the composed `Checker`: it runs the model through its side, keeps the states and the seen table,
/// and answers the Checker's questions. It decides nothing.
package struct ComposedCheck<Side: ComposedSide> {
    typealias Output = Checker.Machine.Output
    package private(set) var side: Side
    package var stored: [Side.State] = []
    package var keys: [Side.Key: Int] = [:]
    package var levels: [Int] = []
    package var edges = 0
    package var sends = 0
    package var confirms = 0
    package var verdict: String?
    /// The lead finding's trace, from a start; for a broken invariant, the arrival that broke it is the last.
    package var trace: [Side.State] = []
    package var violated: [Side.Claim] = []
    /// What exploring found: each finding's arrival and the invariants it broke, each one's path to the state it was
    /// reached from, and the path to each stop reported, as state numbers from a start.
    package var findings: Findings?
    package var findingArrivals: [Side.State] = []
    package var findingClaims: [[Side.Claim]] = []
    package var findingPaths: [Int: [Int]] = [:]
    package var stopPaths: [Int: [Int]] = [:]
    /// Every invariant some finding broke.
    package var broken: Set<Side.Claim> { Set(findingClaims.joined()) }
    /// The state each stored state was first reached from, 0 for a start, so a met goal has a shortest path.
    /// [dent] The Checker's PathSearch should give a goal's path, as it gives a finding's.
    package var parents: [Int] = []
    /// For each goal some arrival met first: the path to the state it was reached from, and the arrival.
    package var goalWitnesses: [Side.Claim: (path: [Int], arrival: Side.State)] = [:]
    /// The goals some state met, and whether the search went through every state.
    package var goals: GoalReport?
    /// Each temporal claim's result, once the graph is judged.
    package var temporal: [Side.Claim: TemporalStatus] = [:]
    /// For each broken temporal claim with a behavior inside the graph: the path, then the loop (empty for a broken
    /// `always` outside any conditional).
    package var temporalTraces: [Side.Claim: Trace] = [:]
    /// The graph the temporal claims were judged on.
    package var temporalGraph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])

    package init(_ side: Side, budget: Int) throws {
        self.side = side
        let temporalOrder = side.temporalClaims
        // Moves in graph order.
        var moves: [Side.Move] = []
        var arrivalMoves: [Side.Move?] = []
        var currentMove: Side.Move?
        var pending: [Output] = []
        var arrivals: [Side.State] = []
        var current: Side.State?
        var level = 1
        var expanding = 0
        var lastViolation: [Side.Claim] = []
        let invariantOrder = side.invariants
        let goalOrder = side.goals
        var lastArrival: Side.State?
        var model = Checker(budget: budget, goals: goalOrder.count, invariants: invariantOrder.count,
                            usesView: side.usesView, frozenFields: side.frozenFields, shorterStops: side.shorterStops,
                            temporalClaims: temporalOrder.count)
        // The turns that can run, listed into one buffer that every poll reuses.
        var turns: [Checker._Turn] = []
        func send(_ action: Checker.Machine.Action) throws {
            sends += 1
            try ComposedDrive.send(action, to: &model, turns: &turns, said: &pending)
        }
        func nextArrival() throws {
            if arrivals.isEmpty {
                current = nil
                if expanding == 0 {
                    try send(.initialsDone)
                } else {
                    // Which answer counts depends on whether a move survived the freeze, which the Checker decides.
                    let source = stored[expanding - 1]
                    try send(.expanded(stoppedWithMoves: try self.side.stopped(source, hasMove: true),
                                       stoppedWithout: try self.side.stopped(source, hasMove: false)))
                }
            } else {
                current = arrivals.removeFirst()
                currentMove = arrivalMoves.removeFirst()
                let source = expanding > 0 ? stored[expanding - 1] : nil
                let permitted = try source.map { try self.side.permitted(from: $0, to: current!) } ?? true
                let fields = try self.side.freezeFields(from: source, to: current!)
                try send(.arrive(changed: fields.changed, containsGoal: fields.containsGoal, permitted: permitted))
            }
        }
        var explored = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
        var searchingLoops = false
        try send(.start)
        while !pending.isEmpty || (verdict == nil && searchingLoops) {
            // [dent] The temporal check's loop search takes turns only when sent.
            if pending.isEmpty {
                try send(.searchLoops)
                continue
            }
            let output = pending.removeFirst()
            if case .verdict(_, let report) = output { goals = report }
            switch output {
            case .initialStates:
                arrivals = self.side.starts
                arrivalMoves = arrivals.map { _ in nil }
                try nextArrival()
            case .expand(let id):
                let state = id.number
                expanding = state
                level = levels[state - 1] + 1
                let successors = try self.side.moves(from: stored[state - 1])
                arrivals = successors.map(\.to)
                arrivalMoves = successors.map(\.move)
                try nextArrival()
            case .checkConstraint: try send(.constraint(holds: try self.side.constraintHolds(at: current!)))
            case .lookUpIdentity:
                // A view can make the arrival the same state as one stored with a different value: it moved.
                let seen = keys[try self.side.key(of: current!, atLevel: level)] ?? 0
                try send(.identity(seen: seen, moved: seen > 0 && !self.side.same(stored[seen - 1], current!)))
            case .probeTemporal, .temporal:
                try self.side.probe(from: expanding > 0 ? stored[expanding - 1] : nil, to: current!)
                try send(.probed)
            case .fairness(let graph):
                explored = graph
                temporalGraph = graph
                searchingLoops = true
                try send(.promised(fairness: try self.side.promises(over: graph, states: stored, moves: moves)))
            case .temporalClaim(let number):
                try send(.answered(claim: try self.side.claim(temporalOrder[number.number - 1], over: explored,
                                                               states: stored)))
            case .temporalVerdict(let claim, let status, let trace):
                temporal[temporalOrder[claim.number - 1]] = status
                if status == .violated && !trace.path.isEmpty {
                    temporalTraces[temporalOrder[claim.number - 1]] = trace
                }
            case .reachability:
                let met = try self.side.met(at: current!)
                for goal in met where goalWitnesses[goal] == nil {
                    goalWitnesses[goal] = (path(to: expanding), current!)
                }
                try send(.observedGoals(found: GoalSet(members: goalOrder.map(met.contains))))
            case .invariants:
                lastViolation = try self.side.broken(at: current!, atLevel: level)
                lastArrival = current!
                try send(.safety(broken: InvariantSet(members: invariantOrder.map(lastViolation.contains))))
            case .found:
                // Said after the arrival's fate, so the arrival is the one whose invariants were asked last.
                findingArrivals.append(lastArrival!)
                findingClaims.append(lastViolation)
            case .findings(let found):
                findings = found
                // A finding at an initial arrival has no path: its trace is the arrival alone.
                for number in 1..<found.sources.count + 1 where found.sources[number - 1] == 0 {
                    findingPaths[number] = []
                }
            case .finding(let number, let path):
                findingPaths[number] = path.path
            case .stopped(let at, let path):
                stopPaths[at.number] = path.path
            case .admitted(let id):
                stored.append(current!)
                parents.append(expanding)
                keys[try self.side.key(of: current!, atLevel: level)] = id.number
                levels.append(level)
                if expanding > 0 {
                    edges += 1
                    moves.append(currentMove!)
                }
                try nextArrival()
            case .retained:
                if expanding > 0 {
                    edges += 1
                    moves.append(currentMove!)
                }
                try nextArrival()
            case .skipped: try nextArrival()
            case .confirm(let from, let to):
                confirms += 1
                let target = stored[to.number - 1]
                try send(.stepped(taken: try self.side.moves(from: stored[from.number - 1]).contains {
                    self.side.same($0.to, target)
                }))
            case .verdict(.broken, _) where findings!.lead == 0 && findings!.leadStop == 0:
                // Nothing the search found: a temporal claim broke, and carries its own behavior.
                verdict = "temporal broken"
            case .verdict(.broken, _) where findings!.lead == 0:
                verdict = "deadlock"
                trace = stopPaths[findings!.leadStop]!.map { stored[$0 - 1] }
            case .verdict(.broken, _):
                verdict = "broken"
                let lead = findings!.lead
                trace = findingPaths[lead]!.map { stored[$0 - 1] } + [findingArrivals[lead - 1]]
                violated = findingClaims[lead - 1]
            case .verdict(.holds, _): verdict = "holds"
            case .verdict(.undecided, _): verdict = "undecided"
            case .noInitialStates: verdict = "no initial states"
            case .checkerBug: verdict = "checker bug"
            }
        }
    }

    /// The states from a start to `state`, by number, along the way each was first reached. Empty for 0.
    package func path(to state: Int) -> [Int] {
        var path: [Int] = []
        var at = state
        while at > 0 {
            path.append(at)
            at = parents[at - 1]
        }
        return path.reversed()
    }

    /// The states along `path`, then `arrival` when there is one, each with the move into it: nil for the start, and
    /// for a step that stays where it is.
    package func steps(_ path: [Int], then arrival: Side.State? = nil) throws -> [(move: Side.Move?, state: Side.State)] {
        var steps: [(move: Side.Move?, state: Side.State)] = []
        let states = path.map { stored[$0 - 1] } + (arrival.map { [$0] } ?? [])
        for (index, state) in states.enumerated() {
            var move: Side.Move?
            if index > 0, !side.same(states[index - 1], state) {
                guard let found = try side.moves(from: states[index - 1]).first(where: { side.same($0.to, state) }) else {
                    throw ComposedRefusal(action: "a path with no move into its state \(index)")
                }
                move = found.move
            }
            steps.append((move, state))
        }
        return steps
    }
}

/// Drives the Checker's struct in place, as an actor of the one runtime would: apply the input, then take turns until
/// none runs. The struct is passed `inout`, so listing its turns reads it where it is instead of copying it out of the
/// closure's box.
enum ComposedDrive {
    static func send(_ action: Checker.Machine.Action, to model: inout Checker,
                     turns: inout [Checker._Turn], said: inout [Checker.Machine.Output]) throws {
        guard model._applyBeyondCheckedSizes(action) else { throw ComposedRefusal(action: "\(action)") }
        said += model._said
        model._said.removeAll(keepingCapacity: true)
        var taken = 0
        while takeTurn(&model, turns: &turns) {
            said += model._said
            model._said.removeAll(keepingCapacity: true)
            taken += 1
            if taken > 1_000_000_000 { fatalError("after \(action), turns never stop: \(turns)") }
        }
    }

    /// Takes the first turn that runs; false when none does.
    private static func takeTurn(_ model: inout Checker, turns: inout [Checker._Turn]) -> Bool {
        turns.removeAll(keepingCapacity: true)
        model._turns { turns.append($0) }
        for turn in turns where model._take(turn) { return true }
        return false
    }
}
