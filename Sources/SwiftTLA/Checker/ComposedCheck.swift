// Answer the Checker's questions for graph consumers that need numbered states and exact moves.
// The actor's settling check and linked composition supply their own moves to the same search.

struct ComposedRefusal: Error, CustomStringConvertible {
    let action: String
    var description: String { "the composed Checker refused \(action)" }
}

/// What the composed Checker's outer edge asks of a model: its starts, each state's moves, and its claims at a state.
/// The side supplies the model's observations. Checker decides admission, order and termination.
package protocol ComposedSide {
    associatedtype State
    associatedtype Key: Hashable
    associatedtype Move: Equatable
    associatedtype Claim: Hashable

    var starts: [State] { get }
    /// The state's identity at a level: two arrivals with the same key are one state.
    func key(of state: State, atLevel level: Int) throws -> Key
    /// Whether two states are the same value. A view can give two values one key.
    func same(_ one: State, _ other: State) -> Bool
    /// Every move from the state, in the model's order.
    func moves(from state: State) throws -> [(move: Move, to: State)]
    /// Expand a stored state, reusing any moves its invariant checks needed on arrival.
    mutating func expand(from state: State) throws -> [(move: Move, to: State)]
    /// Whether the check explores the state (`@Constraint`).
    func constraintHolds(at state: State) throws -> Bool
    /// Whether the check follows the move (`@ActionConstraint`).
    func permitted(from source: State, to target: State) throws -> Bool
    /// Whether the state is a stop the check reports: no move, and some process has not finished.
    func stopped(_ state: State, hasMove: Bool) throws -> Bool
    var invariants: [Claim] { get }
    var goals: [Claim] { get }
    /// The invariants the state breaks.
    mutating func broken(at state: State, atLevel level: Int) throws -> [Claim]
    /// The goals the state meets.
    func met(at state: State) throws -> Set<Claim>

    var usesView: Bool { get }
    /// The temporal claims, in the order the Checker numbers them.
    var temporalClaims: [Claim] { get }
    /// One analysis of the retained topology, reused for all the Checker's claim questions.
    mutating func judgment(over graph: StateGraph, states: [State], moves: [Move]) throws -> ComposedJudgment<Claim>
}

extension ComposedSide {
    package mutating func expand(from state: State) throws -> [(move: Move, to: State)] {
        try moves(from: state)
    }
    package var usesView: Bool { false }
    package var temporalClaims: [Claim] { [] }
    package mutating func judgment(over graph: StateGraph, states: [State], moves: [Move]) throws -> ComposedJudgment<Claim> {
        throw ComposedRefusal(action: "a temporal claim of a model with none")
    }
}

/// The graph uses one-based state and edge numbers. An unnamed cycle step is an implicit stutter,
/// numbered zero for Replay. Preserve the edge selected by the ranked search, even between parallel moves.
package typealias ComposedJudgment<Claim> = (Claim) throws -> TemporalAnalysis<Int, Int?>

private extension TemporalAnalysis where State == Int, Action == Int? {
    var reply: (TemporalStatus, Trace) {
        let status: TemporalStatus = switch self.status {
        case .satisfied: .satisfied
        case .violated: .violated
        case .vacuous: .vacuous
        case .unavailable: .unavailable
        }
        if let witness {
            return (status, Trace(path: witness.prefix, loop: Array(witness.cycle.dropFirst()),
                edges: (witness.prefixActions + witness.cycleActions).map { $0 ?? 0 }))
        }
        return (status, Trace(path: [], loop: [], edges: []))
    }
}

/// The outer edge of the composed `Checker`: it runs the model through its side, keeps the states and the seen table,
/// and answers the Checker's questions. It decides nothing.
package struct ComposedCheck<Side: ComposedSide> {
    typealias Output = Checker.Output
    package private(set) var side: Side
    package var stored: [Side.State] = []
    package private(set) var keys: [Side.Key: Int] = [:]
    private var levels: [Int] = []
    package var edges = 0
    package var verdict: String?
    /// The lead finding's trace, from a start; for a broken invariant, the arrival that broke it is the last.
    package var trace: [Side.State] = []
    package var violated: [Side.Claim] = []
    /// What exploring found: each finding's arrival and the invariants it broke, each one's path to the state it was
    /// reached from, and the path to each stop reported, as state numbers from a start.
    package var findings: Findings?
    package var findingArrivals: [Side.State] = []
    package var findingMoves: [Side.Move?] = []
    package var findingEdges: [Int: [Int]] = [:]
    package var stopEdges: [Int: [Int]] = [:]
    package private(set) var moves: [Side.Move] = []
    private var incoming: [Side.Move?] = []
    package var findingClaims: [[Side.Claim]] = []
    package var findingPaths: [Int: [Int]] = [:]
    package var stopPaths: [Int: [Int]] = [:]
    /// Every invariant some finding broke.
    package var broken: Set<Side.Claim> { Set(findingClaims.joined()) }
    /// The state each stored state was first reached from, 0 for a start, so a met goal has a shortest path.
    package var parents: [Int] = []
    /// For each goal some arrival met first: the path to the state it was reached from, and the arrival.
    package var goalWitnesses: [Side.Claim: (path: [Int], arrival: Side.State, move: Side.Move?)] = [:]
    /// The goals some state met, and whether the search went through every state.
    package var goals: GoalReport?
    /// Each temporal claim's result, once the graph is judged.
    package var temporal: [Side.Claim: TemporalStatus] = [:]
    /// Each broken temporal claim carries its replayed path and loop.
    package var temporalTraces: [Side.Claim: Trace] = [:]
    /// The graph retained by the Checker in move order, available even without authored temporal claims.
    package var exploredGraph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])

    package init(_ side: Side, budget: Int) throws {
        self.side = side
        let temporalOrder = side.temporalClaims
        var row: [(move: Side.Move?, to: Side.State)] = []
        var next = 0
        var currentMove: Side.Move?
        var currentKey: Side.Key?
        var pending: [Output] = []
        var lastMove: Side.Move?
        var current: Side.State?
        var level = 1
        var expanding = 0
        var lastViolation: [Side.Claim] = []
        let invariantOrder = side.invariants
        let goalOrder = side.goals
        var lastArrival: Side.State?
        var engine = CheckerRun(configuration: .init(
            budget: budget, goals: goalOrder.count, invariants: invariantOrder.count,
            usesView: side.usesView, frozenFields: 0, shorterStops: false,
            stopOnViolation: false, stopOnReachability: false, retainGraph: true, temporalClaims: temporalOrder.count))
        func send(_ action: Checker.StepInput) throws {
            pending += try engine.send(action)
        }
        func nextArrival() throws {
            if next == row.count {
                current = nil
                if expanding == 0 {
                    try send(.initialsDone)
                } else {
                    let source = stored[expanding - 1]
                    try send(.expanded(stoppedWithMoves: try self.side.stopped(source, hasMove: true),
                                       stoppedWithout: try self.side.stopped(source, hasMove: false)))
                }
            } else {
                currentKey = nil
                (currentMove, current) = row[next]
                next += 1
                let source = expanding > 0 ? stored[expanding - 1] : nil
                let permitted = try source.map { try self.side.permitted(from: $0, to: current!) } ?? true
                try send(.arrive(changed: FieldSet(members: []), containsGoal: FieldSet(members: []), permitted: permitted))
            }
        }
        var judge: ComposedJudgment<Side.Claim>?
        try send(.start)
        while !pending.isEmpty {
            let output = pending.removeFirst()
            if case .verdict(_, let report) = output { goals = report }
            switch output {
            case .initialStates:
                row = self.side.starts.map { (nil, $0) }
                next = 0
                try nextArrival()
            case .expand(let id):
                let state = id.number
                expanding = state
                level = engine.level + 1
                let successors = try self.side.expand(from: stored[state - 1])
                row = successors.map { ($0.move, $0.to) }
                next = 0
                try nextArrival()
            case .probeStop, .finished:
                throw ComposedRefusal(action: "an event-only question in a retained search")
            case .checkConstraint: try send(.constraint(holds: try self.side.constraintHolds(at: current!)))
            case .lookUpIdentity:
                // A view can make the arrival the same state as one stored with a different value: it moved.
                let key = try self.side.key(of: current!, atLevel: level)
                currentKey = key
                let seen = keys[key] ?? 0
                try send(.identity(seen: seen, moved: seen > 0 && !self.side.same(stored[seen - 1], current!)))
            case .probeTemporal, .temporal:
                // Linked temporal claims are evaluated on the retained graph. Actor runs have no temporal claims.
                try send(.probed)
            case .fairness(let graph):
                exploredGraph = graph
                judge = try self.side.judgment(over: graph, states: stored, moves: moves)
            case .temporalClaim(let number):
                guard let judge, temporalOrder.indices.contains(number.number - 1) else {
                    throw ComposedRefusal(action: "temporal question without its graph or claim")
                }
                let (status, trace) = try judge(temporalOrder[number.number - 1]).reply
                try send(.judged(status: status, trace: trace))
            case .temporalVerdict(let claim, let status, let trace):
                temporal[temporalOrder[claim.number - 1]] = status
                if status == .violated && !trace.path.isEmpty {
                    temporalTraces[temporalOrder[claim.number - 1]] = trace
                }
            case .reachability:
                let met = try self.side.met(at: current!)
                for goal in met where goalWitnesses[goal] == nil {
                    goalWitnesses[goal] = (path(to: expanding), current!, currentMove)
                }
                try send(.observedGoals(found: GoalSet(members: goalOrder.map(met.contains))))
            case .invariants:
                lastViolation = try self.side.broken(at: current!, atLevel: level)
                lastArrival = current!
                lastMove = currentMove
                try send(.safety(broken: InvariantSet(members: invariantOrder.map(lastViolation.contains))))
            case .found:
                // Said after the arrival's fate, so the arrival is the one whose invariants were asked last.
                findingArrivals.append(lastArrival!)
                findingMoves.append(lastMove)
                findingClaims.append(lastViolation)
            case .findings(let found):
                findings = found
                // A finding at an initial arrival has no path: its trace is the arrival alone.
                for number in 1..<found.sources.count + 1 where found.sources[number - 1] == 0 {
                    findingPaths[number] = []
                }
            case .finding(let number, let path):
                findingPaths[number] = path.path
                findingEdges[number] = path.edges
            case .stopped(let at, let path):
                stopPaths[at.number] = path.path
                stopEdges[at.number] = path.edges
            case .admitted(let id):
                stored.append(current!)
                parents.append(expanding)
                incoming.append(currentMove)
                guard let currentKey else { throw ComposedRefusal(action: "admission without an identity") }
                keys[currentKey] = id.number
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
            case .confirm(let from, let to, let edge):
                let graph = engine.exploredGraph
                guard moves.indices.contains(edge - 1), graph.offsets[from.number - 1] <= edge - 1,
                      edge <= graph.offsets[from.number], graph.targets[edge - 1] == to.number else {
                    throw ComposedRefusal(action: "missing replay move")
                }
                let selected = moves[edge - 1]
                let target = stored[to.number - 1]
                try send(.stepped(taken: try self.side.moves(from: stored[from.number - 1]).contains {
                    guard $0.move == selected else { return false }
                    if self.side.same($0.to, target) { return true }
                    return try keys[self.side.key(of: $0.to, atLevel: levels[from.number - 1] + 1)] == to.number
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
        exploredGraph = engine.exploredGraph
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

    /// Reconstruct the discovery path to a goal.
    package func steps(_ path: [Int]) throws -> [(move: Side.Move?, state: Side.State)] {
        try steps(path, edges: nil, loopCount: 0)
    }

    /// Keep the loop boundary. An unlabelled move in a fair prefix cannot
    /// be inferred from a flattened path or used as a finite safety step.
    package func steps(_ trace: Trace) throws -> [(move: Side.Move?, state: Side.State)] {
        guard let first = trace.path.first, exploredGraph.initial.contains(first),
              let root = trace.path.last, trace.loop.isEmpty || trace.loop.last == root,
              trace.edges.count + 1 == trace.path.count + trace.loop.count else {
            throw ComposedRefusal(action: "invalid trace shape")
        }
        return try steps(trace.path + trace.loop, edges: trace.edges, loopCount: trace.loop.count)
    }

    private func steps(_ path: [Int], edges: [Int]?, loopCount: Int) throws -> [(move: Side.Move?, state: Side.State)] {
        var result: [(move: Side.Move?, state: Side.State)] = []
        for (index, id) in path.enumerated() {
            guard id > 0, id <= stored.count else { throw ComposedRefusal(action: "unknown trace state") }
            let move: Side.Move?
            if index == 0 {
                move = nil
            } else if let edges {
                let edge = edges[index - 1]
                if edge == 0 {
                    guard path[index - 1] == id,
                          EngineGraphs.implicitStep(at: index - 1, pathCount: path.count - loopCount, loopCount: loopCount) else {
                        throw ComposedRefusal(action: "invalid implicit stutter")
                    }
                    move = nil
                } else {
                    let source = path[index - 1]
                    guard edge <= moves.count, EngineGraphs.connects(edge, from: source, to: id, in: exploredGraph) else {
                        throw ComposedRefusal(action: "unknown trace edge")
                    }
                    move = moves[edge - 1]
                }
            } else {
                move = incoming[id - 1]
            }
            result.append((move, stored[id - 1]))
        }
        return result
    }
}
