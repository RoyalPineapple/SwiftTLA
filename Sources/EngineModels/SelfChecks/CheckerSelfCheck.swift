import SwiftTLA
import SwiftTLAMacros

/// The composed Checker checked whole: every part wired, on every small graph, against a brute-force answer.
///
/// Out loud: pick a graph of `size` states (which edges, which states are initial, which break the safety claim,
/// which meet the goal, whether a state with no move is a deadlock) and a budget. Play the outer edge for that graph:
/// answer each question the Checker asks, and hand it each state's arrivals in every order, since an author's model
/// may list its moves in any order. When the Checker gives its verdict, compare it with an answer that tries every
/// path.
///
/// What the graphs leave out: two moves between the same states (they reach the same target, so the Checker sees
/// one arrival twice, which `identity` already answers as seen), action names (the edge keeps them; the Checker's
/// trace is states only), views, freezes, constraints and temporal claims (their answers are fixed here: no view,
/// nothing frozen, every state and move allowed, no temporal claims).
@TLAModel
struct CheckerSelfCheck {
    let size: Int
    /// Bit `(s - 1) * size + (t - 1)` is set when state `s` has a move to state `t`.
    let edges: Int
    /// Bit `s - 1` is set when state `s` is initial, breaks the safety claim, or meets the goal.
    let initial: Int
    let bad: Int
    let goal: Int
    /// A state with no move is a deadlock.
    let deadlock: Bool
    let budget: Int
    /// Negative control. Leave Replay waiting for the edge it asked us to confirm.
    let withholdConfirmation: Bool

    @Owned private(set) var checker: Checker
    private(set) var started = false
    /// The Checker's questions, oldest first.
    private(set) var questions: [Question] = []
    /// The arrivals of the state being expanded (of the initial states, when `expanding` is 0) not yet handed over.
    private(set) var arrivals: [Int] = []
    /// The edge owes the Checker its next arrival, or word that there are no more.
    private(set) var choosing = false
    private(set) var expanding = 0
    private(set) var current = 0
    /// The author's state behind each of the Checker's state numbers.
    private(set) var stored: [Int] = []
    /// Record the caller's observations independently of the Checker's findings and graph.
    /// The first bad source is -1 before any failure and 0 for an initial violation.
    private(set) var badSource = -1
    private(set) var firstStop = 0
    private(set) var stopFirst = false
    private(set) var edgeSources: [Int] = []
    private(set) var edgeTargets: [Int] = []
    /// The caller commits roots, physical slots and completed rows at the protocol boundary.
    /// The author's concrete states in edgeSources and edgeTargets remain independent.
    private(set) var roots: [Int] = []
    private(set) var slots: [Int] = []
    private(set) var ends: [Int] = [0]
    private(set) var publications = 0
    private(set) var summaries = 0
    private(set) var reportedFindings: [Int] = []
    private(set) var reportedStops: [Int] = []
    /// The author's state of each finding's arrival, and what the Checker said it found.
    private(set) var findingStates: [Int] = []
    /// What the Checker said it found: how many findings, the lead finding's number and the lead stop's state.
    private(set) var findingCount = 0
    private(set) var lead = 0
    private(set) var leadStop = 0
    /// The verdict: 0 before it, then 1 holds, 2 broken, 3 undecided; a broken claim's trace as the author's states.
    private(set) var verdict = 0
    private(set) var trace: [Int] = []
    private(set) var reached = false
    private(set) var searchedAll = false
    private(set) var noInitialStates = false
    private(set) var bug = false

    init(size: Int, edges: Int, initial: Int, bad: Int, goal: Int, deadlock: Bool, budget: Int,
         withholdConfirmation: Bool) {
        self.size = size
        self.edges = edges
        self.initial = initial
        self.bad = bad
        self.goal = goal
        self.deadlock = deadlock
        self.budget = budget
        self.withholdConfirmation = withholdConfirmation
        checker = Checker(budget: budget, goals: 1, invariants: 1, usesView: false, frozenFields: 0,
                                               shorterStops: false, stopOnViolation: false,
                                               stopOnReachability: false, retainGraph: true, temporalClaims: 0)
    }

    @Fair @Action mutating func begin() throws {
        try #when(!started)
        try checker.start()
        started = true
    }

    /// Hand over any arrival still owed, in any order.
    @Fair @Action mutating func arrive(@In(1...3) state: Int) throws {
        try #when(choosing && arrivals.contains(state))
        try checker.arrive(changed: FieldSet(members: []), containsGoal: FieldSet(members: []), permitted: true)
        choosing = false
        current = state
        arrivals = arrivals.filter { $0 != state }
    }

    @Fair @Action mutating func noMoreArrivals() throws {
        try #when(choosing && arrivals.isEmpty)
        if expanding == 0 {
            try checker.initialsDone()
        } else {
            try checker.expanded(stoppedWithMoves: false, stoppedWithout: deadlock)
            ends.append(slots.count)
            if deadlock && firstStop == 0 && !movesFrom(expanding) {
                firstStop = expanding
                stopFirst = badSource == -1
            }
        }
        choosing = false
    }

    /// The Checker's questions the edge answers, as the edge keeps them.
    enum Question: Hashable, Sendable {
        case initialStates, expand(state: Int), checkConstraint, lookUpIdentity, probe, reachability, invariants
        case admitted, nextArrival, topology, confirm(from: Int, to: Int, edge: Int)
    }

    /// Answer the oldest question.
    @Fair @Action mutating func answer() throws {
        try #when(!questions.isEmpty)
        // The answer's own questions join the end of the queue, so the oldest is still first when it is dropped.
        switch questions[0] {
        case .initialStates:
            expanding = 0
            arrivals = (1...size).filter { isInitial($0) }
            choosing = true
        case .expand(let state):
            expanding = stored[state - 1]
            arrivals = (1...size).filter { hasEdge(stored[state - 1], $0) }
            choosing = true
        case .checkConstraint: try checker.constraint(holds: true)
        case .lookUpIdentity: try checker.identity(seen: seenNumber, moved: false)
        case .probe: try checker.probed()
        case .reachability: try checker.observedGoals(found: GoalSet(members: [isGoal(current)]))
        case .invariants:
            try checker.safety(broken: InvariantSet(members: [isBad(current)]))
            if badSource == -1 && isBad(current) { badSource = expanding }
        case .admitted:
            stored.append(current)
            choosing = true
        case .nextArrival: choosing = true
        case .topology:
            try checker.sealed(graph: offered, projected: [])
            publications += 1
        case .confirm(let from, let to, let edge):
            try #when(!withholdConfirmation)
            try checker.stepped(taken: matchesMove(from, to, edge))
        }
        questions.removeFirst()
    }

    /// A limit can interrupt any row, even before the first expansion.
    var offered: StateGraph {
        StateGraph(count: stored.count, offsets: ends + Array(repeating: slots.count, count: stored.count + 1 - ends.count),
                   targets: slots, initial: roots)
    }

    /// Each retained move has a global one-based position in arrival order.
    func matchesMove(_ from: Int, _ to: Int, _ edge: Int) -> Bool {
        from > 0 && from <= stored.count && to > 0 && to <= stored.count
            && edge > 0 && edge <= edgeSources.count && edge <= edgeTargets.count
            && edgeSources[edge - 1] == stored[from - 1] && edgeTargets[edge - 1] == stored[to - 1]
            && hasEdge(stored[from - 1], stored[to - 1])
    }

    private mutating func recordMove() {
        if expanding > 0 {
            edgeSources.append(expanding)
            edgeTargets.append(current)
        }
    }

    /// Questions join the queue; what the Checker reports is kept as the edge reads it.
    @Outputs(of: \Self.checker)
    private mutating func asked(_ output: Checker.Output) {
        // An answer is final, even if the next message repeats exactly the same answer.
        if noInitialStates || verdict != 0 { bug = true }
        switch output {
        case .probeStop, .finished: bug = true
        case .initialStates: questions.append(.initialStates)
        case .expand(let state): questions.append(.expand(state: state.number))
        case .checkConstraint: questions.append(.checkConstraint)
        case .lookUpIdentity: questions.append(.lookUpIdentity)
        case .probeTemporal, .temporal: questions.append(.probe)
        case .reachability: questions.append(.reachability)
        case .invariants: questions.append(.invariants)
        case .admitted(let state):
            if state.number != stored.count + 1 || seenNumber != 0 { bug = true }
            if expanding == 0 { roots.append(state.number) } else { slots.append(state.number) }
            recordMove()
            questions.append(.admitted)
        case .retained(let state):
            if state.number != seenNumber { bug = true }
            if expanding > 0 { slots.append(state.number) }
            recordMove()
            questions.append(.nextArrival)
        case .skipped: questions.append(.nextArrival)
        case .topology: questions.append(.topology)
        case .confirm(let from, let to, let edge):
            questions.append(.confirm(from: from.number, to: to.number, edge: edge))
        case .found: findingStates.append(current)
        case .findings(let found):
            summaries += 1
            findingCount = found.sources.count
            lead = found.lead
            leadStop = found.leadStop
        case .finding(let number, let path):
            reportedFindings.append(number)
            if !reportEndsAt(path.path, badSource) { bug = true }
        case .stopped(let state, let path):
            reportedStops.append(state.number)
            if path.path.isEmpty || path.path[path.path.count - 1] != state.number { bug = true }
        case .verdict(let said, let goals):
            reached = goals.reached.members[0]
            searchedAll = goals.searchedAll
            switch said {
            case .holds: verdict = 1
            case .broken(let found):
                verdict = 2
                trace = found.path.map { stored[$0 - 1] }
            case .undecided: verdict = 3
            }
        case .noInitialStates: noInitialStates = true
        case .checkerBug: bug = true
        // The graphs have no temporal claims, so the Checker has nothing to ask about them.
        case .fairness, .temporalClaim, .temporalVerdict, .evaluate, .trigger, .analysis: bug = true
        }
    }

    // MARK: The brute-force answer, which reads only the graph and tries every path

    func bit(_ mask: Int, _ index: Int) -> Bool {
        (mask / [1, 2, 4, 8, 16, 32, 64, 128, 256][index]) % 2 == 1
    }

    /// The Checker's number for the current state, or 0 when it is new. The last candidate, one past the stored states,
    /// is always there and stands for "not stored".
    var seenNumber: Int { numberOf(current) }

    func numberOf(_ state: Int) -> Int {
        (1...stored.count + 1).filter { $0 > stored.count || stored[$0 - 1] == state }.min()! % (stored.count + 1)
    }

    func isInitial(_ state: Int) -> Bool { bit(initial, state - 1) }
    func isBad(_ state: Int) -> Bool { bit(bad, state - 1) }
    func isGoal(_ state: Int) -> Bool { bit(goal, state - 1) }
    func hasEdge(_ source: Int, _ target: Int) -> Bool { bit(edges, (source - 1) * size + target - 1) }
    func movesFrom(_ state: Int) -> Bool { (1...size).contains { hasEdge(state, $0) } }

    /// A path of exactly `steps` moves, at most two, leads from `source` to `target`. Written out for each length.
    func walks(_ source: Int, _ target: Int, _ steps: Int) -> Bool {
        steps == 0 ? source == target
            : steps == 1 ? hasEdge(source, target)
            : (1...size).contains { middle in hasEdge(source, middle) && hasEdge(middle, target) }
    }

    /// The fewest moves from an initial state to `state`, or -1 when none leads there.
    func distance(_ state: Int) -> Int {
        let from = (1...size).filter { isInitial($0) }
        return from.contains { walks($0, state, 0) } ? 0
            : from.contains { walks($0, state, 1) } ? 1
            : from.contains { walks($0, state, 2) } ? 2 : -1
    }

    func reachable(_ state: Int) -> Bool { distance(state) >= 0 }
    var reachableCount: Int { (1...size).filter { reachable($0) }.count }
    /// A reachable state breaks the claim, or stops with deadlock checked.
    func fails(_ state: Int) -> Bool { reachable(state) && (isBad(state) || deadlock && !movesFrom(state)) }

    func reportEndsAt(_ path: [Int], _ state: Int) -> Bool {
        !path.isEmpty && path[path.count - 1] > 0 && path[path.count - 1] <= stored.count
            && stored[path[path.count - 1] - 1] == state
    }

    // MARK: Claims

    /// The Checker never contradicts itself on a graph the edge plays faithfully.
    @Invariant var neverABug: Bool { !bug }

    /// The oracle counts committed arrivals by authored source. It never uses the
    /// offsets or target IDs offered by the writer to reconstruct its answer.
    @Invariant var publicationMatchesArrivals: Bool {
        publications == 0 ? summaries == 0 && verdict == 0 && checker.graph.count == 0
            : publications == 1 && checker.graph.count == stored.count
                && checker.graph.initial == (1..<stored.count + 1).filter { number in isInitial(stored[number - 1]) }
                && checker.graph.offsets == (0..<stored.count + 1).map { number in
                    edgeSources.filter { source in numberOf(source) <= number }.count
                }
                && checker.graph.targets == edgeTargets.map { state in numberOf(state) }
                && edgeSources.count == edgeTargets.count
    }

    /// Once the Checker answers, an empty start and an ordinary verdict are mutually exclusive.
    @Invariant var noInitialStatesRight: Bool {
        (!noInitialStates && verdict == 0) || (initial == 0 ? noInitialStates && verdict == 0
            : !noInitialStates && (1...3).contains(verdict))
    }

    /// No stop-on-finding, filters or views in this fixture. A complete search must retain
    /// exactly the reachable states. Compute completeness independently of the reported flag.
    @Invariant var coverageRight: Bool {
        verdict == 0 || searchedAll == (reachableCount <= budget)
            && stored.count == (searchedAll ? reachableCount : budget)
            && stored.count == (1...size).filter { stored.contains($0) && reachable($0) }.count
    }

    /// A witnessed failure wins even when the arrival exceeded the state budget.
    @Invariant var knownFailureWins: Bool {
        verdict == 0 || (verdict == 2) == (badSource >= 0 || firstStop > 0)
    }

    /// An initial violation has no predecessor trace. Every other finding and the first
    /// deadlock have one report each, whether or not they supply the verdict's trace.
    @Invariant var reportsRight: Bool {
        verdict == 0 || summaries == 1 && findingStates.count == (badSource >= 0 ? 1 : 0)
            && reportedFindings.count == (badSource > 0 ? 1 : 0)
            && reportedFindings.allSatisfy { $0 == 1 }
            && reportedStops.count == (firstStop > 0 ? 1 : 0)
            && reportedStops.allSatisfy { $0 > 0 && $0 <= stored.count && stored[$0 - 1] == firstStop }
            && lead == (stopFirst || badSource < 0 ? 0 : 1)
            && (stopFirst ? leadStop > 0 && leadStop <= stored.count && stored[leadStop - 1] == firstStop : leadStop == 0)
    }

    @Invariant var holdsRight: Bool {
        verdict != 1 || searchedAll && !(1...size).contains { fails($0) }
    }

    /// "Undecided" only when the reachable states don't fit the budget.
    @Invariant var undecidedRight: Bool { verdict != 3 || reachableCount > budget }

    /// "Broken" only with a trace that is a real path from an initial state. For a finding, the path ends next to the
    /// bad arrival and is a shortest one to it, and without deadlock checking no bad state is nearer. For a stop, it
    /// is a shortest path to the stopped state, with deadlock checked.
    @Invariant var brokenRight: Bool {
        verdict != 2 || realPath && (lead > 0 ? leadFindingRight : leadStopRight)
    }

    var realPath: Bool {
        trace.isEmpty || trace.allSatisfy { $0 >= 1 && $0 <= size } && isInitial(trace[0])
            && (0..<trace.count - 1).allSatisfy { hasEdge(trace[$0], trace[$0 + 1]) }
    }

    var leadFindingRight: Bool {
        lead <= findingStates.count && isBad(findingStates[lead - 1])
            && (trace.isEmpty ? isInitial(findingStates[lead - 1])
                : hasEdge(trace[trace.count - 1], findingStates[lead - 1]))
            && distance(findingStates[lead - 1]) == trace.count
            && (deadlock || (1...size).allSatisfy { !(isBad($0) && reachable($0)) || distance($0) >= trace.count })
    }

    var leadStopRight: Bool {
        deadlock && leadStop > 0 && leadStop <= stored.count && !trace.isEmpty
            && trace[trace.count - 1] == stored[leadStop - 1]
            && trace.count == distance(trace[trace.count - 1]) + 1
            && !movesFrom(trace[trace.count - 1])
    }

    /// Every finding is an arrival that breaks the claim, and the Checker counts them as the edge saw them.
    @Invariant var findingsRight: Bool {
        findingStates.count <= 1 && findingStates.allSatisfy { $0 >= 1 && $0 <= size && isBad($0) && reachable($0) }
            && (verdict == 0 || findingCount == findingStates.count
                && (!searchedAll || !findingStates.isEmpty == (1...size).contains { isBad($0) && reachable($0) }))
    }

    /// The goal counts as reached only when a reachable state meets it, and as unreached after a full search only
    /// when none does.
    @Invariant var goalsRight: Bool {
        verdict == 0 || (!reached || (1...size).contains { isGoal($0) && reachable($0) })
            && (!searchedAll || reached == (1...size).contains { isGoal($0) && reachable($0) })
    }

    /// Every check ends with an answer.
    @Temporal var answers: TemporalProperty {
        .eventually(verdict > 0 || noInitialStates)
    }
}
