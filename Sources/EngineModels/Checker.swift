import SwiftTLA
import SwiftTLAMacros

/// A check of an author's model, made of the engine's own models.
///
/// Out loud: explore every state the model can reach, going on past what breaks a claim so that every claim is
/// decided. For each finding (the first arrival to break an invariant, and the first state the model stops in) find
/// the shortest path to it, have the author's code replay it, and report it. A path that does not replay is a bug in
/// the checker. Once every state is explored, the shared liveness search judges each temporal claim, and a broken
/// one's behavior is replayed the same way. The verdict comes last: broken with the trace of the finding a check
/// that ends at its first finding would report, and the goals some state met; the others are unreached only if every
/// state was explored.
@TLAModel
struct Checker {
    @Outputs enum Output: Hashable, Sendable {
        /// Exploring's questions for the outer edge, passed through.
        case initialStates
        case expand(state: StateID)
        /// A shorter deadlock could still replace a violation. Only ask whether this source stops.
        case probeStop(state: StateID)
        /// A decisive result or the end of event-only validation. No graph is sent.
        case finished(outcome: ExplorationOutcome)
        case checkConstraint, lookUpIdentity, probeTemporal, reachability, invariants, temporal
        case admitted(state: StateID)
        case retained(state: StateID), skipped
        /// Send the sealed graph once, before any tracing or temporal judgment.
        case topology
        /// The arrival is finding `number`, the first to break some invariant.
        case found(number: Int)
        /// What exploring found, then the trace of each finding not at an initial arrival, ending at the state the
        /// arrival came from, and the trace to each stop reported.
        case findings(findings: Findings)
        case finding(number: Int, trace: Trace)
        case stopped(at: StateID, trace: Trace)
        /// Replay's question: does the author's model take this move?
        case confirm(from: StateID, to: StateID, edge: Int)
        /// The temporal check's questions for the outer edge, and its answer for each claim.
        case fairness(graph: StateGraph)
        case temporalClaim(number: ClaimID)
        case evaluate(index: Int, on: StateSet, safety: Bool)
        case trigger(index: Int, on: StateSet)
        case analysis(result: TemporalResult)
        case temporalVerdict(claim: ClaimID, status: TemporalStatus, trace: Trace)
        /// The verdict. When broken, its trace is the lead's: `Findings.lead` or `Findings.leadStop`.
        case verdict(verdict: Verdict, goals: GoalReport)
        case noInitialStates
        /// The checker contradicted itself: a path it found does not exist, or the author's code does not take it.
        case checkerBug
    }

    let budget: Int
    /// How many goals (`@Reachable` claims) and invariants the model has, whether a view decides which states are the
    /// same, how many fields a global freeze watches, and whether a stop later in the first finding's level leads.
    let goals: Int
    let invariants: Int
    let usesView: Bool
    let frozenFields: Int
    let shorterStops: Bool
    let stopOnViolation: Bool
    let stopOnReachability: Bool
    let retainGraph: Bool
    /// How many temporal claims the model has.
    let temporalClaims: Int

    @Owned private(set) var explore: Explore
    @Owned private(set) var paths = PathSearch()
    @Owned private(set) var replay = Replay()
    @Owned private(set) var judge = TemporalJudge()
    /// Zero is idle. A positive claim awaits judgment and a negative one awaits confirmation.
    private(set) var claim = 0
    /// Direct @Always members at the claim root can break on an observed finite arrival.
    /// A fair-only body and every unclassified claim require a closed behavior.
    private(set) var acceptsFinite: [Bool] = []
    /// A stopping check can reserve the last safety answer for unconditional finite failures.
    private(set) var decisiveMoves: [Bool] = []
    /// A positive visit records the first concrete failure of the earliest broken leaf.
    private(set) var boundaries: [BoundaryReceipt] = []
    private(set) var earlierFairFailure = false
    private(set) var visits = 0
    /// A projected graph retains these slots for reporting, never as physical prefix or loop moves.
    private(set) var projected: [Int] = []

    /// Only the sealed topology enters the search models. A graph with no roots is never requested.
    private(set) var graph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
    /// Positive findings precede negative stop IDs. Zero ends the sequence.
    private(set) var tracing = 0
    private(set) var leadTrace = Trace(path: [], loop: [], edges: [])
    /// A failed raw start has a real receipt but no retained path.
    private(set) var temporalStatus = TemporalStatus.satisfied
    private(set) var temporalTrace = Trace(path: [], loop: [], edges: [])

    init(budget: Int, goals: Int, invariants: Int, usesView: Bool, frozenFields: Int, shorterStops: Bool,
         stopOnViolation: Bool, stopOnReachability: Bool, retainGraph: Bool, temporalClaims: Int) {
        self.budget = budget
        self.goals = goals
        self.invariants = invariants
        self.usesView = usesView
        self.frozenFields = frozenFields
        self.shorterStops = shorterStops
        self.stopOnViolation = stopOnViolation
        self.stopOnReachability = stopOnReachability
        self.retainGraph = retainGraph
        self.temporalClaims = temporalClaims
        explore = Explore(budget: budget, goals: goals, invariants: invariants, usesView: usesView,
                          frozenFields: frozenFields, shorterStops: shorterStops, stopOnViolation: stopOnViolation,
                          stopOnReachability: stopOnReachability, retainGraph: retainGraph)
    }

    /// Temporal judgment reads the complete retained graph.
    var temporalHasGraph: Bool { temporalClaims == 0 || retainGraph }
    @Assumption var validGraphPolicy: Bool { temporalHasGraph }

    /// The author selects the root kind before the first arrival. Missing scope admits only fair evidence.
    @Action mutating func scopes(@In([GoalSet(members: [false]), GoalSet(members: [true])]) finite: GoalSet,
                                 @In([GoalSet(members: [false]), GoalSet(members: [true])]) moves: GoalSet) throws {
        try #when(explore.phase == .idle && temporalClaims > 0 && acceptsFinite.isEmpty
                  && finite.members.count == temporalClaims)
        try #when(moves.members.count == temporalClaims)
        try #when((0..<temporalClaims).allSatisfy { claim in
            !moves.members[claim] || (stopOnViolation && invariants > 0 && finite.members[claim])
        })
        decisiveMoves = moves.members
        acceptsFinite = finite.members
        boundaries = (0..<temporalClaims).map { _ in BoundaryReceipt(visit: 0, source: 0, leaf: 0, leading: false) }
    }

    @Action mutating func start() throws {
        try #when(temporalHasGraph && judge.phase == .idle)
        try explore.start()
    }
    @Action mutating func arrive(@In([FieldSet(members: []), FieldSet(members: [false]), FieldSet(members: [true])]) changed: FieldSet,
                                 @In([FieldSet(members: []), FieldSet(members: [false]), FieldSet(members: [true])]) containsGoal: FieldSet,
                                 @In([false, true]) permitted: Bool) throws {
        try explore.arrive(changed: changed, containsGoal: containsGoal, permitted: permitted)
        if !acceptsFinite.isEmpty { visits += 1 }
    }
    @Action mutating func constraint(@In([false, true]) holds: Bool) throws { try explore.constraint(holds: holds) }
    @Action mutating func identity(@In(0...3) seen: Int, @In([false, true]) moved: Bool) throws {
        if decisiveMoves.contains(true) && seen > 0 && !moved && !explore.arrival.initial {
            try explore.reviewMove(seen: seen)
        } else {
            try explore.identity(seen: seen, moved: moved)
        }
    }
    @Action mutating func probed() throws {
        try #when(acceptsFinite.isEmpty)
        try explore.probed(violation: false)
    }

    /// The probe reads the root's safety predicates at the actual endpoint, before projection.
    /// Bind this report to its claim and to the one pending arrival, including excluded starts.
    @Action mutating func observedBoundary(
        @In(Set<[Int]>([[0], [1]])) failed: [Int],
        @In([GoalSet(members: [false]), GoalSet(members: [true])]) leading: GoalSet
    ) throws {
        try #when(!acceptsFinite.isEmpty && visits > 0
                  && failed.count == temporalClaims && leading.members.count == temporalClaims
                  && (0..<temporalClaims).allSatisfy { claim in
                      failed[claim] >= 0 && (failed[claim] == 0 || acceptsFinite[claim])
                          && (!leading.members[claim] || failed[claim] > 0)
                  })
        let source = explore.arrival.initial ? 0 : explore.exploration.head
        // Excluded starts still need the independent root confirmation.
        let broken = !explore.arrival.initial && (0..<temporalClaims).contains { claim in
            leading.members[claim] && decisiveMoves[claim]
        }
        try explore.probed(violation: broken)
        boundaries = (0..<temporalClaims).map { claim in
            failed[claim] > 0 && (boundaries[claim].visit == 0 || failed[claim] < boundaries[claim].leaf)
                ? BoundaryReceipt(visit: visits, source: source, leaf: failed[claim], leading: leading.members[claim])
                : boundaries[claim]
        }
    }
    @Action mutating func observedGoals(@In([GoalSet(members: [false]), GoalSet(members: [true])]) found: GoalSet) throws {
        try explore.observedGoals(found: found)
    }
    @Action mutating func safety(@In([InvariantSet(members: [false]), InvariantSet(members: [true])]) broken: InvariantSet) throws {
        try explore.safety(broken: broken)
    }
    @Action mutating func evaluationFailed() throws {
        try explore.evaluationFailed()
    }
    @Action mutating func checkedStop(@In([false, true]) stopped: Bool) throws {
        try explore.checkedStop(stopped: stopped)
    }
    @Action mutating func initialsDone() throws { try explore.initialsDone() }
    @Action mutating func expanded(@In([false, true]) stoppedWithMoves: Bool, @In([false, true]) stoppedWithout: Bool) throws {
        try explore.expanded(stoppedWithMoves: stoppedWithMoves, stoppedWithout: stoppedWithout)
    }
    @Action mutating func stepped(@In([false, true]) taken: Bool) throws { try replay.stepped(taken: taken) }

    /// A completed exploration asks its next claim. Standalone graph clients enter
    /// the identical protocol on an idle checker, with no subject to explore.
    @Action mutating func analyze(
        @In([TemporalGraph(graph: StateGraph(count: 1, offsets: [0, 0], targets: [], initial: [1]),
                           fairness: Fairness(strong: [], takes: [], enabled: []), stateRanks: [1], actionRanks: [1])]) input: TemporalGraph,
        @In(Set<[TemporalClause]>([[TemporalClause(kind: .eventually, children: 0)]])) formula: [TemporalClause],
        @In([false, true]) safetyPrefixes: Bool, @In([false, true]) fairnessAvailable: Bool
    ) throws {
        try #when(judge.phase == .idle && !formula.isEmpty && !earlierFairFailure)
        try #when((claim > 0 && searchedAll && input.graph.count == graph.count && input.graph.initial == graph.initial)
                  || (temporalClaims == 0 && explore.phase == .idle && retainGraph))
        // A retained claim needs its own declared finite scope. A standalone client
        // supplies that scope with the graph. Conditional branches still need fair evidence.
        try #when(formula.allSatisfy { clause in clause.kind != .collected }
                  || (safetyPrefixes && (claim == 0 || (claim <= acceptsFinite.count && acceptsFinite[claim - 1]))))
        judge.judge(input: input, formula: formula, safetyPrefixes: safetyPrefixes, fairnessAvailable: fairnessAvailable)
    }

    @Action mutating func observedLeaf(
        @In([TemporalNode(kind: .eventually, children: 0, states: [true], moves: [], trigger: [])]) node: TemporalNode
    ) throws {
        try judge.evaluated(node)
    }

    @Action mutating func observedPrefix(@In([Trace(path: [], loop: [], edges: [])]) prefix: Trace) throws {
        try judge.collected(prefix: prefix)
    }

    /// The subject supplies typed predicates, and translates the selected trace
    /// back to the original physical slots before independent confirmation.
    @Outputs(of: \Self.judge)
    private mutating func analyzed(_ output: TemporalJudge.Output) {
        switch output {
        case .evaluate(let index, let mask, let safety): outputs.evaluate(index: index, on: mask, safety: safety)
        case .trigger(let index, let mask): outputs.trigger(index: index, on: mask)
        case .answer(let result):
            earlierFairFailure = claim > 0 && claim <= boundaries.count && boundaries[claim - 1].visit > 0
                && !boundaries[claim - 1].leading && result.status == .violated && !result.trace.loop.isEmpty
            outputs.analysis(result: result)
        }
    }

    /// A finite safety answer has no loop and no implicit stutter. A boundary receipt
    /// identifies the observed final move, which has no concrete slot in the retained row.
    @Action mutating func checkedPrefix(@In([Trace(path: [], loop: [], edges: []), Trace(path: [1], loop: [], edges: [])]) trace: Trace,
                                        @In(0...3) boundary: Int) throws {
        try #when(claim > 0 && claim <= acceptsFinite.count && judge.phase == .idle && !earlierFairFailure)
        try #when(acceptsFinite[claim - 1])
        try #when(trace.loop.isEmpty
            && ((boundary > 0 && boundary == boundaries[claim - 1].visit
                 && ((boundaries[claim - 1].source == 0 && trace.path.isEmpty && trace.edges.isEmpty)
                     || (!trace.path.isEmpty && boundaries[claim - 1].source == trace.path[trace.path.count - 1])))
                || (boundary == 0 && !trace.path.isEmpty)))
        try #when(trace.path.isEmpty
            || (graph.initial.contains(trace.path[0])
                && trace.edges.count + 1 == trace.path.count
                && trace.path.allSatisfy { $0 > 0 && $0 <= graph.count }
                && trace.edges.allSatisfy { $0 > 0 && $0 <= graph.targets.count && !projected.contains($0) }))
        let number = claim
        if trace.path.isEmpty {
            claim = 0
            reportTemporal(number, status: .violated, trace: trace)
        } else {
            claim = -number
            replay.replay(trace: trace)
        }
    }

    /// Both graph consumers use the same fair groups, shortest paths and ranked witness. A supplied
    /// counterexample must replay against the stored labelled edges before this model reports it.
    @Action mutating func judged(@In([TemporalStatus.satisfied, TemporalStatus.violated, TemporalStatus.vacuous,
                                      TemporalStatus.unavailable]) status: TemporalStatus,
                                 @In([Trace(path: [], loop: [], edges: []), Trace(path: [1], loop: [1], edges: [0])]) trace: Trace) throws {
        try #when(claim > 0 && judge.phase == .idle)
        try #when(boundaries.isEmpty || boundaries[claim - 1].visit == 0
                  || (earlierFairFailure && status == .violated))
        if status == .violated {
            try #when(!trace.path.isEmpty && !trace.loop.isEmpty)
            try #when(graph.initial.contains(trace.path[0]))
            try #when(trace.edges.count + 1 == trace.path.count + trace.loop.count)
            try #when(trace.loop[trace.loop.count - 1] == trace.path[trace.path.count - 1])
            try #when(trace.path.allSatisfy { $0 > 0 && $0 <= graph.count })
            try #when(trace.loop.allSatisfy { $0 > 0 && $0 <= graph.count })
            try #when(trace.edges.allSatisfy { $0 >= 0 && $0 <= graph.targets.count && !projected.contains($0) })
        } else {
            try #when(trace.path.isEmpty && trace.loop.isEmpty && trace.edges.isEmpty)
        }
        let number = claim
        if trace.path.isEmpty {
            claim = 0
            reportTemporal(number, status: status, trace: trace)
        } else {
            claim = -number
            replay.replay(trace: trace)
        }
    }

    @Outputs(of: \Self.explore)
    private mutating func explored(_ output: Explore.Output) {
        switch output {
        case .initialStates: outputs.initialStates()
        case .expand(let state): outputs.expand(state: state)
        case .probeStop(let state): outputs.probeStop(state: state)
        case .finished(let outcome): outputs.finished(outcome: outcome)
        case .checkConstraint: outputs.checkConstraint()
        case .lookUpIdentity: outputs.lookUpIdentity()
        case .probeTemporal:
            outputs.probeTemporal()
        case .reachability: outputs.reachability()
        case .invariants: outputs.invariants()
        case .temporal:
            outputs.temporal()
        case .admitted(let state): outputs.admitted(state: state)
        case .retained(let state): outputs.retained(state: state)
        case .skipped: outputs.skipped()
        case .found(let number): outputs.found(number: number)
        case .explored, .stateLimit: outputs.topology()
        case .noInitialStates: askAboutExcludedStarts(after: 0)
        }
    }

    /// Without an admitted start no graph or fair behavior can be judged. Only an observed
    /// failure of a selected finite predicate can supply a counterexample at a raw start.
    private mutating func askAboutExcludedStarts(after answered: Int) {
        let failures = (answered..<boundaries.count).filter { claim in boundaries[claim].visit > 0 }
        if !failures.isEmpty {
            claim = failures[0] + 1
            outputs.temporalClaim(number: ClaimID(number: claim))
        } else if answered > 0 || !explore.sources.isEmpty {
            outputs.finished(outcome: .violation)
        } else {
            outputs.noInitialStates()
        }
    }

    private var lead: Int {
        explore.stopLeads || explore.shorterStop != 0 ? 0 : (explore.sources.isEmpty ? 0 : 1)
    }

    private var leadStop: Int { explore.stopLeads ? explore.stop : explore.shorterStop }

    var findings: Findings {
        Findings(sources: explore.sources, firstBreaks: (0..<invariants).map { claim in
            claim < explore.firstBreaks.count ? explore.firstBreaks[claim] : 0
        }, stop: explore.stop, lead: lead, leadStop: leadStop)
    }

    /// A partial handoff can explain a finding but cannot decide a fair claim.
    var searchedAll: Bool { graph.count > 0 && explore.exploration.outcome == .exhausted }

    /// Rows beyond the last expanded source must be empty. Roots are admitted consecutively.
    /// The owner also checks each physical occurrence against its own committed evidence.
    @Action mutating func sealed(
        @In([StateGraph(count: 1, offsets: [0, 0], targets: [], initial: [1]),
             StateGraph(count: 1, offsets: [0, 1], targets: [1], initial: [1]),
             StateGraph(count: 2, offsets: [0, 1, 1], targets: [2], initial: [1])]) graph: StateGraph,
        @In(Set<[Int]>([[], [1]])) projected: [Int]
    ) throws {
        try #when(retainGraph && self.graph.count == 0
                  && (explore.exploration.outcome == .exhausted || explore.exploration.outcome == .stateLimit))
        try #when(graph.count > 0 && graph.count == explore.exploration.discovered
                  && graph.initial.count == explore.roots && graph.targets.count == explore.occurrences
                  && projected.count == explore.redirects)
        try #when(EngineGraphs.isGraph(NumberedGraph(count: graph.count, offsets: graph.offsets, targets: graph.targets)))
        try #when(!graph.initial.isEmpty && graph.initial.count <= graph.count
                  && (0..<graph.initial.count).allSatisfy { index in graph.initial[index] == index + 1 })
        try #when(graph.offsets[explore.exploration.head] == graph.targets.count)
        try #when((0..<projected.count).allSatisfy { index in
            let slot = projected[index]
            return slot > 0 && slot <= graph.targets.count && (index == 0 || projected[index - 1] < slot)
        })
        self.graph = graph
        self.projected = projected
        let found = findings
        // Initial findings lead the discovery order and have no incoming edge.
        let initials = found.sources.filter { $0 == 0 }.count
        tracing = initials < found.sources.count ? initials + 1 : -found.stop
        outputs.findings(findings: found)
        traceNext()
    }

    /// Finds the shortest path to the next thing to trace, or, with none left, judges the temporal claims.
    private mutating func traceNext() {
        if tracing == 0 && searchedAll && temporalClaims > 0 {
            claim = 1
            outputs.fairness(graph: graph)
            outputs.temporalClaim(number: ClaimID(number: 1))
        } else if tracing == 0 {
            conclude()
        } else {
            let states = 1..<graph.count + 1
            let target = tracing > 0 ? explore.sources[tracing - 1] : -tracing
            paths.find(graph: graph, from: StateSet(members: states.map { graph.initial.contains($0) }),
                       to: StateSet(members: states.map { $0 == target }),
                       within: StateSet(members: states.map { _ in true }),
                       keeping: (0..<graph.targets.count).map { index in !projected.contains(index + 1) })
        }
    }

    /// Reports the replayed trace of the thing traced, and goes on to the next.
    private mutating func traced(_ trace: Trace) {
        if tracing > 0 {
            outputs.finding(number: tracing, trace: trace)
        } else {
            outputs.stopped(at: StateID(number: -tracing), trace: trace)
        }
        if tracing == lead || -tracing == leadStop {
            leadTrace = trace
        }
        if tracing > 0 {
            tracing = tracing < explore.sources.count ? tracing + 1 : -explore.stop
        } else {
            tracing = -tracing == explore.stop && leadStop != explore.stop ? -leadStop : 0
        }
        traceNext()
    }

    /// The verdict: broken with the lead's trace when the search found anything, else with the first broken
    /// temporal claim's behavior; undecided when the search stopped at the budget or a temporal claim stayed open;
    /// else held.
    private mutating func conclude() {
        outputs.verdict(verdict: lead > 0 || leadStop > 0 ? .broken(trace: leadTrace)
                            : (!searchedAll ? .undecided(reason: .stateLimit)
                                : (temporalStatus == .violated ? .broken(trace: temporalTrace)
                                    : (temporalStatus == .unavailable ? .undecided(reason: .temporalClaimsUnchecked)
                                        : (temporalStatus == .vacuous ? .undecided(reason: .noFairBehavior) : .holds)))),
                        goals: GoalReport(reached: EngineGraphs.met(explore.reached, goals: goals), searchedAll: searchedAll))
    }

    /// Keep the first confirmed failure, even when its trace is empty.
    private mutating func noteTemporal(_ status: TemporalStatus, trace: Trace) {
        if temporalStatus != .violated {
            if status == .violated {
                temporalStatus = .violated
                temporalTrace = trace
            } else if status == .unavailable || (status == .vacuous && temporalStatus == .satisfied) {
                temporalStatus = status
            }
        }
    }

    @Outputs(of: \Self.paths)
    private mutating func found(_ output: PathSearch.Output) {
        switch output {
        case .path(let trace): replay.replay(trace: trace)
        case .unreachable: outputs.checkerBug()
        case .reached: outputs.checkerBug()
        }
    }

    @Outputs(of: \Self.replay)
    private mutating func replayed(_ output: Replay.Output) {
        switch output {
        case .confirm(let position):
            let trace = replay.trace
            let from = StateID(number: EngineGraphs.state(at: position - 1, in: trace))
            let to = StateID(number: EngineGraphs.state(at: position, in: trace))
            let edge = trace.edges[position - 1]
            if !projected.contains(edge) && EngineGraphs.connects(edge, from: from.number, to: to.number, in: graph) {
                outputs.confirm(from: from, to: to, edge: edge)
            } else {
                replay.retire()
                outputs.checkerBug()
            }
        case .diverged: outputs.checkerBug()
        case .confirmed:
            let trace = replay.trace
            if claim < 0 {
                let number = -claim
                claim = 0
                reportTemporal(number, status: .violated, trace: trace)
            } else {
                traced(trace)
            }
        }
    }

    private mutating func reportTemporal(_ number: Int, status: TemporalStatus, trace: Trace) {
        earlierFairFailure = false
        noteTemporal(status, trace: trace)
        outputs.temporalVerdict(claim: ClaimID(number: number), status: status, trace: trace)
        if explore.exploration.outcome == .noInitialStates {
            askAboutExcludedStarts(after: number)
        } else if number < temporalClaims {
            claim = number + 1
            outputs.temporalClaim(number: ClaimID(number: claim))
        } else {
            conclude()
        }
    }

    /// Replay knows the trace. Only its owner has the original rows and their edge ordinals.
    @Invariant var confirmationMatchesGraph: Bool {
        !replay.replaying || (replay.step >= 0 && replay.step < replay.trace.edges.count
            && replay.step + 1 < replay.trace.path.count + replay.trace.loop.count
            && !projected.contains(replay.trace.edges[replay.step])
            && EngineGraphs.connects(replay.trace.edges[replay.step], from: EngineGraphs.state(at: replay.step, in: replay.trace),
                                     to: EngineGraphs.state(at: replay.step + 1, in: replay.trace), in: graph))
    }

    @Invariant var receiptBoundToAnArrival: Bool {
        acceptsFinite.isEmpty || (acceptsFinite.count == temporalClaims && boundaries.count == temporalClaims
            && (0..<temporalClaims).allSatisfy { claim in
                boundaries[claim].visit == 0 || (acceptsFinite[claim] && boundaries[claim].leaf > 0 && boundaries[claim].visit <= visits
                    && boundaries[claim].source >= 0 && boundaries[claim].source <= explore.exploration.discovered)
            })
    }

    @Invariant var temporalOrder: Bool {
        claim == 0
            || (explore.exploration.outcome == .noInitialStates && graph.count == 0 && graph.initial.isEmpty
                && claim > 0 && claim <= boundaries.count
                && boundaries[claim - 1].visit > 0 && boundaries[claim - 1].source == 0)
            || (searchedAll && tracing == 0 && claim >= -temporalClaims && claim <= temporalClaims)
    }
}
