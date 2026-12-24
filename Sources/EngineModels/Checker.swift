import SwiftTLA
import SwiftTLAMacros

/// A check of an author's model, made of the engine's own models.
///
/// Out loud: explore every state the model can reach. If a state breaks a safety claim, find the shortest path to
/// it, have the author's code replay it, and report it. A path that does not replay is a bug in the checker. Every
/// verdict comes with the goals some state met; the others are unreached only if every state was explored.
///
/// A model with temporal claims is undecided unless a safety claim breaks: liveness (FairLoopSearch) is not wired
/// yet [dent], and nothing may say "holds" beyond what was checked.
@TLAModel
struct Checker {
    @Outputs enum Output: Hashable, Sendable {
        /// Exploring's questions for the outer edge, passed through.
        case initialStates
        case expand(state: StateID)
        /// Whether the author's model stops at `state`, asked while a violation waits for a shorter stop.
        case checkStop(state: StateID)
        case checkConstraint, lookUpIdentity, probeTemporal, reachability, invariants, temporal
        case admitted(state: StateID)
        case retained, skipped
        /// Replay's question: does the author's model take this move?
        case confirm(from: StateID, to: StateID)
        /// The verdict. A broken claim's trace ends at the state before the arrival that broke it (at the stuck state
        /// for a deadlock), and is empty when an initial arrival broke it. The outer edge knows which claim it answered.
        case verdict(verdict: Verdict, goals: GoalReport)
        case noInitialStates
        /// The checker contradicted itself: a path it found does not exist, or the author's code does not take it.
        case checkerBug
    }

    let budget: Int
    /// How many goals (`@Reachable` claims) the model has, whether a view decides which states are the same, how
    /// many fields a global freeze watches, and whether a stop later in a violation's level is the shorter finding.
    let goals: Int
    let usesView: Bool
    let frozenFields: Int
    let shorterStops: Bool
    /// Whether the model has temporal claims, which this check does not decide yet.
    let temporalClaims: Bool

    @Owned private(set) var explore: Explore
    @Owned private(set) var paths = PathSearch()
    @Owned private(set) var replay = Replay()

    init(budget: Int, goals: Int, usesView: Bool, frozenFields: Int, shorterStops: Bool, temporalClaims: Bool) {
        self.budget = budget
        self.goals = goals
        self.usesView = usesView
        self.frozenFields = frozenFields
        self.shorterStops = shorterStops
        self.temporalClaims = temporalClaims
        explore = Explore(budget: budget, goals: goals, usesView: usesView, frozenFields: frozenFields,
                          shorterStops: shorterStops, stopOnViolation: true, stopOnReachability: false)
    }

    @Action mutating func start() throws { try explore.start() }
    @Action mutating func arrive(@In([FieldSet(members: []), FieldSet(members: [false]), FieldSet(members: [true])]) changed: FieldSet,
                                 @In([FieldSet(members: []), FieldSet(members: [false]), FieldSet(members: [true])]) containsGoal: FieldSet,
                                 @In([false, true]) permitted: Bool) throws {
        try explore.arrive(changed: changed, containsGoal: containsGoal, permitted: permitted)
    }
    @Action mutating func constraint(@In([false, true]) holds: Bool) throws { try explore.constraint(holds: holds) }
    @Action mutating func identity(@In(0...3) seen: Int, @In([false, true]) moved: Bool) throws {
        try explore.identity(seen: seen, moved: moved)
    }
    @Action mutating func probed() throws { try explore.probed() }
    @Action mutating func observedGoals(@In([GoalSet(members: [false]), GoalSet(members: [true])]) found: GoalSet) throws {
        try explore.observedGoals(found: found)
    }
    @Action mutating func safety(@In([false, true]) violation: Bool) throws { try explore.safety(violation: violation) }
    @Action mutating func initialsDone() throws { try explore.initialsDone() }
    @Action mutating func expanded(@In([false, true]) stoppedWithMoves: Bool, @In([false, true]) stoppedWithout: Bool) throws {
        try explore.expanded(stoppedWithMoves: stoppedWithMoves, stoppedWithout: stoppedWithout)
    }
    @Action mutating func stop(@In([false, true]) found: Bool) throws { try explore.stop(found: found) }
    @Action mutating func stepped(@In([false, true]) taken: Bool) throws { try replay.stepped(taken: taken) }

    @Outputs(of: \Self.explore)
    private mutating func explored(_ output: Explore.Output) {
        switch output {
        case .initialStates: outputs.initialStates()
        case .expand(let state): outputs.expand(state: state)
        case .checkStop(let state): outputs.checkStop(state: state)
        case .checkConstraint: outputs.checkConstraint()
        case .lookUpIdentity: outputs.lookUpIdentity()
        case .probeTemporal: outputs.probeTemporal()
        case .reachability: outputs.reachability()
        case .invariants: outputs.invariants()
        case .temporal: outputs.temporal()
        case .admitted(let state): outputs.admitted(state: state)
        case .retained: outputs.retained()
        case .skipped: outputs.skipped()
        case .explored:
            outputs.verdict(verdict: temporalClaims ? .undecided(reason: .temporalClaimsUnchecked) : .holds,
                            goals: goalReport(searchedAll: true))
        case .stateLimit: outputs.verdict(verdict: .undecided(reason: .stateLimit), goals: goalReport(searchedAll: false))
        case .noInitialStates: outputs.noInitialStates()
        case .broken(let from, let graph): search(to: from, in: graph)
        case .goal(let from, let graph): search(to: from, in: graph)
        case .deadlock(let at, let graph): search(to: at.number, in: graph)
        }
    }

    /// Finds the shortest path to `state`. A finding at an initial arrival (`state` zero) has an empty path.
    private mutating func search(to state: Int, in graph: StateGraph) {
        if state == 0 {
            outputs.verdict(verdict: .broken(trace: Trace(path: [], loop: [])), goals: goalReport(searchedAll: false))
        } else {
            let states = 1..<graph.count + 1
            paths.find(graph: graph, from: StateSet(members: states.map { graph.initial.contains($0) }),
                           to: StateSet(members: states.map { $0 == state }),
                           within: StateSet(members: states.map { _ in true }))
        }
    }

    @Outputs(of: \Self.paths)
    private mutating func found(_ output: PathSearch.Output) {
        switch output {
        case .path(let trace): replay.replay(trace: trace)
        case .unreachable: outputs.checkerBug()
        }
    }

    @Outputs(of: \Self.replay)
    private mutating func replayed(_ output: Replay.Output) {
        switch output {
        case .confirm(let from, let to): outputs.confirm(from: from, to: to)
        case .diverged: outputs.checkerBug()
        case .confirmed(let trace): outputs.verdict(verdict: .broken(trace: trace), goals: goalReport(searchedAll: false))
        }
    }

    /// The goals some state met. The rest are unreached only after a search of every state.
    private func goalReport(searchedAll: Bool) -> GoalReport {
        GoalReport(reached: GoalSet(members: (0..<goals).map { goal in
            goal < explore.reached.members.count && explore.reached.members[goal]
        }), searchedAll: searchedAll)
    }
}
