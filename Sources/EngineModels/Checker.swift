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
    /// One-based claim waiting for the shared liveness search, or zero when no reply is due.
    private(set) var pendingClaim = 0
    /// Direct @Always members at the claim root can break on an observed finite arrival.
    /// A fair-only body and every unclassified claim require a closed behavior.
    private(set) var acceptsFinite: [Bool] = []
    /// A stopping check can reserve the last safety answer for unconditional finite failures.
    private(set) var checksMoves = false
    /// A positive visit records the first concrete arrival that broke a boundary predicate, before admission.
    private(set) var boundaryVisit: [Int] = []
    private(set) var boundarySource: [Int] = []
    private(set) var visits = 0
    private(set) var pendingBoundary = false
    /// A projected graph retains these slots for reporting, never as physical prefix or loop moves.
    private(set) var projected: [Int] = []

    /// The claim awaiting replay of its counterexample. No new claim may begin until replay completes.
    private(set) var temporalBroken = 0
    /// Only the sealed topology enters the search models. A graph with no roots is never requested.
    private(set) var graph = StateGraph(count: 0, offsets: [0], targets: [], initial: [])
    private(set) var tracing: [Int] = []
    private(set) var leadTrace = Trace(path: [], loop: [], edges: [])
    /// The temporal claims' answers for the verdict: the first broken one's behavior, and whether any was left
    /// undecided, or said nothing because no fair behavior exists.
    private(set) var temporalTrace = Trace(path: [], loop: [], edges: [])
    private(set) var temporalBrokeAny = false
    private(set) var temporalOpen = false
    private(set) var temporalVacuous = false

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
                                 @In([false, true]) moves: Bool) throws {
        try #when(explore.phase == .idle && temporalClaims > 0 && acceptsFinite.isEmpty
                  && finite.members.count == temporalClaims)
        try #when(!moves || (stopOnViolation && invariants > 0 && finite.members.contains(true)))
        checksMoves = moves
        acceptsFinite = finite.members
        boundaryVisit = (0..<temporalClaims).map { _ in 0 }
        boundarySource = boundaryVisit
    }

    @Action mutating func start() throws {
        try #when(temporalHasGraph)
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
        if checksMoves && seen > 0 && !moved && !explore.arrival.initial {
            try explore.reviewMove(seen: seen)
        } else {
            try explore.identity(seen: seen, moved: moved)
        }
    }
    @Action mutating func probed() throws {
        try #when(acceptsFinite.isEmpty)
        try explore.probed()
    }

    /// The probe reads the root's safety predicates at the actual endpoint, before projection.
    /// Bind this report to its claim and to the one pending arrival, including excluded starts.
    @Action mutating func observedBoundary(@In([GoalSet(members: [false]), GoalSet(members: [true])]) failed: GoalSet) throws {
        try #when(pendingBoundary && !acceptsFinite.isEmpty && visits > 0
                  && failed.members.count == temporalClaims
                  && (0..<temporalClaims).allSatisfy { claim in !failed.members[claim] || acceptsFinite[claim] })
        let source = explore.arrival.initial ? 0 : explore.exploration.head
        try explore.probed()
        boundarySource = (0..<temporalClaims).map { claim in
            failed.members[claim] && boundaryVisit[claim] == 0 ? source : boundarySource[claim]
        }
        boundaryVisit = (0..<temporalClaims).map { claim in
            failed.members[claim] && boundaryVisit[claim] == 0 ? visits : boundaryVisit[claim]
        }
        pendingBoundary = false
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
    /// A finite safety answer has no loop and no implicit stutter. A boundary receipt
    /// identifies the observed final move, which has no concrete slot in the retained row.
    @Action mutating func checkedPrefix(@In([Trace(path: [], loop: [], edges: []), Trace(path: [1], loop: [], edges: [])]) trace: Trace,
                                        @In(0...3) boundary: Int) throws {
        try #when(pendingClaim > 0 && pendingClaim <= acceptsFinite.count)
        try #when(acceptsFinite[pendingClaim - 1])
        try #when(trace.loop.isEmpty
            && ((boundary > 0 && boundary == boundaryVisit[pendingClaim - 1]
                 && ((boundarySource[pendingClaim - 1] == 0 && trace.path.isEmpty && trace.edges.isEmpty)
                     || (!trace.path.isEmpty && boundarySource[pendingClaim - 1] == trace.path[trace.path.count - 1])))
                || (boundary == 0 && !trace.path.isEmpty)))
        try #when(trace.path.isEmpty
            || (graph.initial.contains(trace.path[0])
                && trace.edges.count + 1 == trace.path.count
                && trace.path.allSatisfy { $0 > 0 && $0 <= graph.count }
                && trace.edges.allSatisfy { $0 > 0 && $0 <= graph.targets.count && !projected.contains($0) }))
        let claim = pendingClaim
        pendingClaim = 0
        if trace.path.isEmpty {
            reportTemporal(claim, status: .violated, trace: trace)
        } else {
            temporalBroken = claim
            replay.replay(trace: trace)
        }
    }

    /// Both graph consumers use the same fair groups, shortest paths and ranked witness. A supplied
    /// counterexample must replay against the stored labelled edges before this model reports it.
    @Action mutating func judged(@In([TemporalStatus.satisfied, TemporalStatus.violated, TemporalStatus.vacuous,
                                      TemporalStatus.unavailable]) status: TemporalStatus,
                                 @In([Trace(path: [], loop: [], edges: []), Trace(path: [1], loop: [1], edges: [0])]) trace: Trace) throws {
        try #when(pendingClaim > 0)
        try #when(boundaryVisit.isEmpty || boundaryVisit[pendingClaim - 1] == 0)
        try #when((status == .violated && !trace.path.isEmpty && !trace.loop.isEmpty
                   && graph.initial.contains(trace.path[0])
                   && trace.edges.count + 1 == trace.path.count + trace.loop.count
                   && trace.loop[trace.loop.count - 1] == trace.path[trace.path.count - 1]
                   && trace.path.allSatisfy { $0 > 0 && $0 <= graph.count }
                   && trace.loop.allSatisfy { $0 > 0 && $0 <= graph.count }
                   && trace.edges.allSatisfy { $0 >= 0 && $0 <= graph.targets.count && !projected.contains($0) })
                  || (status != .violated && trace.path.isEmpty && trace.loop.isEmpty && trace.edges.isEmpty))
        let number = pendingClaim
        pendingClaim = 0
        if trace.path.isEmpty {
            reportTemporal(number, status: status, trace: trace)
        } else {
            temporalBroken = number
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
            if !acceptsFinite.isEmpty { pendingBoundary = true }
            outputs.probeTemporal()
        case .reachability: outputs.reachability()
        case .invariants: outputs.invariants()
        case .temporal:
            if !acceptsFinite.isEmpty { pendingBoundary = true }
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
        let failures = (answered..<boundaryVisit.count).filter { claim in boundaryVisit[claim] > 0 }
        if !failures.isEmpty {
            pendingClaim = failures[0] + 1
            outputs.temporalClaim(number: ClaimID(number: pendingClaim))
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
            projected[index] > 0 && projected[index] <= graph.targets.count
                && (index == 0 || projected[index - 1] < projected[index])
        })
        self.graph = graph
        self.projected = projected
        let found = findings
        tracing = (1..<found.sources.count + 1).filter { number in found.sources[number - 1] != 0 }
            + (found.stop == 0 ? [] : [-found.stop])
            + (found.leadStop == 0 || found.leadStop == found.stop ? [] : [-found.leadStop])
        outputs.findings(findings: found)
        traceNext()
    }

    /// Finds the shortest path to the next thing to trace, or, with none left, judges the temporal claims.
    private mutating func traceNext() {
        if tracing.isEmpty && searchedAll && temporalClaims > 0 {
            pendingClaim = 1
            outputs.fairness(graph: graph)
            outputs.temporalClaim(number: ClaimID(number: 1))
        } else if tracing.isEmpty {
            conclude()
        } else {
            let states = 1..<graph.count + 1
            let target = tracing[0] > 0 ? explore.sources[tracing[0] - 1] : -tracing[0]
            paths.find(graph: graph, from: StateSet(members: states.map { graph.initial.contains($0) }),
                       to: StateSet(members: states.map { $0 == target }),
                       within: StateSet(members: states.map { _ in true }),
                       keeping: (0..<graph.targets.count).map { index in !projected.contains(index + 1) })
        }
    }

    /// Reports the replayed trace of the thing traced, and goes on to the next.
    private mutating func traced(_ trace: Trace) {
        if tracing[0] > 0 {
            outputs.finding(number: tracing[0], trace: trace)
        } else {
            outputs.stopped(at: StateID(number: -tracing[0]), trace: trace)
        }
        if tracing[0] == lead || -tracing[0] == leadStop {
            leadTrace = trace
        }
        tracing = Array(tracing.dropFirst())
        traceNext()
    }

    /// The verdict: broken with the lead's trace when the search found anything, else with the first broken
    /// temporal claim's behavior; undecided when the search stopped at the budget or a temporal claim stayed open;
    /// else held.
    private mutating func conclude() {
        outputs.verdict(verdict: lead > 0 || leadStop > 0 ? .broken(trace: leadTrace)
                            : (!searchedAll ? .undecided(reason: .stateLimit)
                                : (temporalBrokeAny ? .broken(trace: temporalTrace)
                                    : (temporalOpen ? .undecided(reason: .temporalClaimsUnchecked)
                                        : (temporalVacuous ? .undecided(reason: .noFairBehavior) : .holds)))),
                        goals: GoalReport(reached: GoalSet(members: (0..<goals).map { goal in
                            goal < explore.reached.members.count && explore.reached.members[goal]
                        }), searchedAll: searchedAll))
    }

    /// Keeps what a temporal claim's answer means for the verdict.
    private mutating func noteTemporal(_ status: TemporalStatus, trace: Trace) {
        if status == .violated && !temporalBrokeAny {
            temporalBrokeAny = true
            temporalTrace = trace
        }
        if status == .unavailable {
            temporalOpen = true
        }
        if status == .vacuous {
            temporalVacuous = true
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
        case .confirm(let from, let to, let edge):
            if !projected.contains(edge) && EngineGraphs.connects(edge, from: from.number, to: to.number, in: graph) {
                outputs.confirm(from: from, to: to, edge: edge)
            } else {
                replay.retire()
                outputs.checkerBug()
            }
        case .diverged: outputs.checkerBug()
        case .confirmed(let trace):
            if temporalBroken > 0 {
                let number = temporalBroken
                temporalBroken = 0
                reportTemporal(number, status: .violated, trace: trace)
            } else {
                traced(trace)
            }
        }
    }

    private mutating func reportTemporal(_ number: Int, status: TemporalStatus, trace: Trace) {
        noteTemporal(status, trace: trace)
        outputs.temporalVerdict(claim: ClaimID(number: number), status: status, trace: trace)
        if explore.exploration.outcome == .noInitialStates {
            askAboutExcludedStarts(after: number)
        } else if number < temporalClaims {
            pendingClaim = number + 1
            outputs.temporalClaim(number: ClaimID(number: pendingClaim))
        } else {
            conclude()
        }
    }

    /// Replay knows the trace. Only its owner has the original rows and their edge ordinals.
    @Invariant var confirmationMatchesGraph: Bool {
        !replay.replaying || (replay.step >= 0 && replay.step < replay.trace.edges.count
            && replay.step + 1 < replay.path.count
            && !projected.contains(replay.trace.edges[replay.step])
            && EngineGraphs.connects(replay.trace.edges[replay.step], from: replay.path[replay.step],
                                     to: replay.path[replay.step + 1], in: graph))
    }

    @Invariant var receiptBoundToAnArrival: Bool {
        acceptsFinite.isEmpty || (acceptsFinite.count == temporalClaims && boundaryVisit.count == temporalClaims
            && boundarySource.count == temporalClaims && (0..<temporalClaims).allSatisfy { claim in
                boundaryVisit[claim] == 0 || (acceptsFinite[claim] && boundaryVisit[claim] <= visits
                    && boundarySource[claim] >= 0 && boundarySource[claim] <= explore.exploration.discovered)
            })
    }

    @Invariant var temporalOrder: Bool {
        (pendingClaim == 0 && temporalBroken == 0)
            || (explore.exploration.outcome == .noInitialStates && graph.count == 0 && graph.initial.isEmpty
                && pendingClaim > 0 && pendingClaim <= boundaryVisit.count && temporalBroken == 0
                && boundaryVisit[pendingClaim - 1] > 0 && boundarySource[pendingClaim - 1] == 0)
            || (searchedAll && tracing.isEmpty
            && ((pendingClaim > 0 && pendingClaim <= temporalClaims && temporalBroken == 0)
                || (temporalBroken > 0 && temporalBroken <= temporalClaims && pendingClaim == 0)))
    }
}
