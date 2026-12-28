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
    /// Only direct and conjunctive root safety members have finite-prefix authority.
    var safetyClaims: Set<Claim> { get }
    /// Observe the actual candidate, including a rejected or redirected endpoint. A nil source marks a start.
    func brokenSafety(from source: State?, to target: State) throws -> Set<Claim>
    /// One analysis of the retained topology, reused for all the Checker's claim questions.
    mutating func judgment(over graph: StateGraph, states: [State], moves: [Move], redirects: Set<Int>) throws -> ComposedJudgment<Claim>
}

extension ComposedSide {
    package mutating func expand(from state: State) throws -> [(move: Move, to: State)] {
        try moves(from: state)
    }
    package var usesView: Bool { false }
    package var temporalClaims: [Claim] { [] }
    package var safetyClaims: Set<Claim> { [] }
    package func brokenSafety(from source: State?, to target: State) throws -> Set<Claim> {
        throw ComposedRefusal(action: "missing finite predicate")
    }
    package mutating func judgment(over graph: StateGraph, states: [State], moves: [Move], redirects: Set<Int>) throws -> ComposedJudgment<Claim> {
        throw ComposedRefusal(action: "a temporal claim of a model with none")
    }
}

/// The graph uses one-based state and edge numbers. An unnamed cycle step is an implicit stutter,
/// numbered zero for Replay. Preserve the edge selected by the ranked search, even between parallel moves.
package typealias ComposedJudgment<Claim> = (Claim) throws -> (TemporalStatus, Trace)

extension TemporalAnalysisStatus {
    var authored: TemporalStatus {
        switch self {
        case .satisfied: .satisfied
        case .violated: .violated
        case .vacuous: .vacuous
        case .unavailable: .unavailable
        }
    }
}

/// The outer edge of the composed `Checker`: it runs the model through its side, keeps the states and the seen table,
/// and answers the Checker's questions. It decides nothing.
package struct ComposedCheck<Side: ComposedSide> {
    typealias Output = Checker.Output
    package private(set) var side: Side
    private var columns = CheckedColumns<Side.State, Side.Move>()
    package var stored: [Side.State] { columns.states }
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
    package var moves: [Side.Move] { columns.moves }
    private var incoming: [Side.Move?] = []
    private var incomingSlots: [Int] = []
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
    /// The move after a checked prefix when the final arrival has no concrete retained slot.
    package private(set) var boundaries: [Side.Claim: (visit: Int, move: Side.Move?, state: Side.State)] = [:]
    /// The graph retained by the Checker in move order, available even without authored temporal claims.
    package var exploredGraph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])

    package init(_ side: Side, budget: Int) throws {
        self.side = side
        var rows: PhysicalRows? = .init()
        try run(budget: budget, rows: &rows)
    }

    private mutating func run(budget: Int, rows: inout PhysicalRows?) throws {
        let temporalOrder = side.temporalClaims
        var row: [(move: Side.Move?, to: Side.State)] = []
        var next = 0
        var currentMove: Side.Move?
        var currentKey: Side.Key?
        var nextRequest: Output?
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
            guard nextRequest == nil else { throw ComposedRefusal(action: "overlapping composed replies") }
            let previous = engine.found
            nextRequest = try engine.question(after: action) { from, to, slot, first in
                let occurrence = try columns.receipt(slot, from: from, to: to, in: exploredGraph)
                guard !occurrence.redirected, !first || exploredGraph.initial.contains(from) else { return false }
                let actual = try side.moves(from: stored[from - 1])
                let index = occurrence.visit - 1
                return actual.indices.contains(index) && actual[index].move == occurrence.move
                    && side.same(actual[index].to, occurrence.actual)
            }
            try consume(after: previous)
        }
        func consume(after previous: Int) throws {
            if engine.answered != nil {
                let (claim, status, trace) = try engine.takeAnswer()
                guard temporalOrder.indices.contains(claim.number - 1) else {
                    throw ComposedRefusal(action: "unrequested composed verdict")
                }
                temporal[temporalOrder[claim.number - 1]] = status
                if status == .violated { temporalTraces[temporalOrder[claim.number - 1]] = trace }
            }
            if engine.found != previous {
                guard let lastArrival, engine.found == previous + 1 else {
                    throw ComposedRefusal(action: "finding without an arrival")
                }
                findingArrivals.append(lastArrival)
                findingMoves.append(lastMove)
                findingClaims.append(lastViolation)
            }
        }
        var judge: ComposedJudgment<Side.Claim>?
        let safety = side.safetyClaims
        var probes: [Side.Claim: (visit: Int, source: Int, move: Side.Move?, state: Side.State)] = [:]
        if !safety.isEmpty {
            try send(.scopes(finite: .init(members: temporalOrder.map(safety.contains)), moves: false))
        }
        var keeper = 0
        func retainMove(to target: Int, redirected: Bool) throws {
            guard expanding > 0 else { return }
            guard let currentMove, let current else { throw ComposedRefusal(action: "missing move") }
            keeper += 1
            guard rows != nil, stored.indices.contains(target - 1), redirected || side.same(current, stored[target - 1]) else {
                throw ExplorationError.configurationMismatch
            }
            let slot = try columns.append(currentMove, actual: current, redirected: redirected, visit: next, keptInRow: keeper)
            try rows!.append(from: expanding, to: target, slot: slot)
            if redirected { engine.excludedSlots.insert(columns.moves.count - 1) }
            edges = moves.count
        }
        var redirected = false
        try send(.start)
        func nextArrival() throws {
            if next == row.count {
                current = nil
                if expanding == 0 {
                    try send(.initialsDone)
                } else {
                    let source = stored[expanding - 1]
                    try send(.expanded(stoppedWithMoves: try self.side.stopped(source, hasMove: true),
                                       stoppedWithout: try self.side.stopped(source, hasMove: false)))
                    guard rows != nil else { throw ExplorationError.configurationMismatch }
                    try rows!.close(expanding)
                }
            } else {
                currentKey = nil
                (currentMove, current) = row[next]
                next += 1
                let source = expanding > 0 ? stored[expanding - 1] : nil
                guard let current else { throw ComposedRefusal(action: "missing arrival") }
                let permitted = try source.map { try side.permitted(from: $0, to: current) } ?? true
                let previous = engine.found
                let resolved = try engine.review(permitted: permitted, constraint: {
                    try side.constraintHolds(at: current)
                }, identity: {
                    let key = try side.key(of: current, atLevel: level)
                    currentKey = key
                    let seen = keys[key]
                    redirected = seen.map { !side.same(stored[$0 - 1], current) } ?? false
                    return (seen.map { $0 - 1 }, redirected)
                }, safetyProbe: { visit in
                    guard !safety.isEmpty else { return [] }
                    let failed = try side.brokenSafety(from: source, to: current)
                    guard failed.isSubset(of: safety) else { throw ComposedRefusal(action: "unscoped boundary claim") }
                    for claim in failed where probes[claim] == nil {
                        probes[claim] = (visit, expanding, currentMove, current)
                    }
                    return temporalOrder.map(failed.contains)
                }, goals: {
                    let met = try side.met(at: current)
                    for goal in met where goalWitnesses[goal] == nil {
                        goalWitnesses[goal] = (path(to: expanding), current, currentMove)
                    }
                    return goalOrder.map(met.contains)
                }, invariants: {
                    lastViolation = try side.broken(at: current, atLevel: level)
                    lastArrival = current
                    lastMove = currentMove
                    return invariantOrder.map(lastViolation.contains)
                })
                try consume(after: previous)
                nextRequest = resolved
            }
        }
        while let output = nextRequest {
            nextRequest = nil
            if case .verdict(_, let report) = output {
                goals = report
                findings = engine.findings
                if let findings {
                    for (index, source) in findings.sources.enumerated() where source == 0 { findingPaths[index + 1] = [] }
                }
                for (key, path) in engine.findingPaths {
                    findingPaths[key] = path.path
                    findingEdges[key] = path.edges
                }
                for (key, path) in engine.stops {
                    stopPaths[key] = path.path
                    stopEdges[key] = path.edges
                }
            }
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
                keeper = 0
                try nextArrival()
            case .probeStop, .finished:
                throw ComposedRefusal(action: "an event-only question in a retained search")
            case .checkConstraint, .lookUpIdentity, .probeTemporal, .temporal, .reachability, .invariants:
                throw ComposedRefusal(action: "unanswered arrival question")
            case .topology:
                guard let writer = rows.take() else { throw ExplorationError.configurationMismatch }
                exploredGraph = try writer.finish(count: stored.count, complete: engine.closedAllRows)
                try columns.verify(exploredGraph)
                try send(.sealed(graph: exploredGraph, projected: columns.redirects.keys.sorted().map { $0 + 1 }))
            case .temporalClaim(let number):
                if judge == nil {
                    judge = try self.side.judgment(over: exploredGraph, states: stored, moves: moves, redirects: engine.excludedSlots)
                }
                guard let judge, temporalOrder.indices.contains(number.number - 1) else {
                    throw ComposedRefusal(action: "temporal question without its graph or claim")
                }
                let claim = temporalOrder[number.number - 1]
                let (status, trace) = try judge(claim)
                if let probe = probes[claim],
                   status != .violated || !trace.loop.isEmpty || path(to: probe.source).count + 1 <= trace.path.count {
                    boundaries[claim] = (probe.visit, probe.move, probe.state)
                    try send(.checkedPrefix(trace: discoveryTrace(to: probe.source), boundary: probe.visit))
                } else if status == .violated && trace.loop.isEmpty {
                    try send(.checkedPrefix(trace: trace, boundary: 0))
                } else {
                    try send(.judged(status: status, trace: trace))
                }
            case .admitted(let id):
                guard let current, let currentKey else { throw ComposedRefusal(action: "admission without identity") }
                try columns.admit(current, as: id)
                parents.append(expanding)
                incoming.append(currentMove)
                incomingSlots.append(expanding == 0 ? 0 : columns.moves.count + 1)
                keys[currentKey] = id.number
                levels.append(level)
                guard rows != nil else { throw ExplorationError.configurationMismatch }
                if expanding == 0 { try rows!.root(id.number) }
                try retainMove(to: id.number, redirected: false)
                try nextArrival()
            case .retained(let id):
                guard let currentKey, keys[currentKey] == id.number else { throw ExplorationError.configurationMismatch }
                try retainMove(to: id.number, redirected: redirected)
                try nextArrival()
            case .skipped: try nextArrival()
            case .found, .findings, .finding, .stopped, .temporalVerdict, .fairness, .confirm:
                throw ComposedRefusal(action: "internal message escaped ordered driver")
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
        if let writer = rows.take() {
            exploredGraph = try writer.finish(count: stored.count, complete: false)
            try columns.verify(exploredGraph)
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

    /// One-based physical receipts for the discovery chain. An initial arrival has no
    /// incoming occurrence. Subsequent arrivals keep the slot recorded before append.
    package func discoveryTrace(to state: Int) -> Trace {
        let prefix = path(to: state)
        return Trace(path: prefix, loop: [], edges: prefix.dropFirst().map { incomingSlots[$0 - 1] })
    }

    /// Reconstruct the discovery path to a goal.
    package func steps(_ path: [Int]) throws -> [(move: Side.Move?, state: Side.State)] {
        try steps(path, edges: nil, loopCount: 0)
    }

    /// A finite boundary move is not a retained slot, even if its key matches a stored representative.
    package func temporalSteps(for claim: Side.Claim) throws -> [(move: Side.Move?, state: Side.State)] {
        guard let trace = temporalTraces[claim] else { throw ComposedRefusal(action: "no claim witness") }
        guard let boundary = boundaries[claim] else { return try steps(trace) }
        var result = trace.path.isEmpty ? [] : try steps(trace)
        result.append((boundary.move, boundary.state))
        return result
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
                    guard edge > 0, edge <= moves.count else { throw ComposedRefusal(action: "unknown trace edge") }
                    do {
                        let occurrence = try columns.receipt(edge, from: source, to: id, in: exploredGraph)
                        guard !occurrence.redirected else { throw ComposedRefusal(action: "redirected replay move") }
                        move = occurrence.move
                    } catch ExplorationError.configurationMismatch {
                        throw ComposedRefusal(action: "unknown trace edge")
                    }
                }
            } else {
                move = incoming[id - 1]
            }
            result.append((move, stored[id - 1]))
        }
        return result
    }
}
