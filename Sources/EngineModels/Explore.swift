import SwiftTLA
import SwiftTLAMacros

/// Which states can the author's model reach, and does any of them break a safety claim?
///
/// Out loud: ask for the initial states and review each one as it arrives. Then take the states in the order they
/// were found. For each one, ask for its successors and review each of them. A new state is admitted and waits its
/// turn. A graph check keeps the moves for replay and temporal judgment. A streaming check keeps only the frontier
/// counts and findings and can end at the first violation or goal. A full check goes on so that every claim is
/// decided: the first arrival to break each invariant, and the first state the model stops in. It ends when every
/// admitted state has been expanded, or at the full budget.
///
/// It also notes what a check that ends at its first finding would report, the lead: the first finding, unless a stop
/// came first, or, when the check asks for the shorter finding, a stop with no move at a later source of the same
/// level, which is one move shorter.
///
/// `ExplorationControl` keeps the order and the budget. `ArrivalReview` decides what happens to each arrival, and asks
/// its questions through this model. The outer edge runs the author's model and keeps the seen table; it decides
/// nothing.
@TLAModel
struct Explore {
    @Outputs enum Output: Hashable, Sendable {
        /// Questions for the outer edge.
        case initialStates
        case expand(state: StateID)
        /// A shorter deadlock could still replace a violation. Only ask whether this source stops.
        case probeStop(state: StateID)
        /// A decisive result or the end of event-only validation. No graph is sent.
        case finished(outcome: ExplorationOutcome)
        case checkConstraint, lookUpIdentity, probeTemporal, reachability, invariants, temporal
        /// What happened to the arrival. A new state takes the next number.
        case admitted(state: StateID)
        case retained, skipped
        /// The arrival is finding `number`: it is the first to break some invariant.
        case found(number: Int)
        /// The end of exploring, with the graph and what was found: after every state, or at the budget.
        case explored(graph: StateGraph, findings: Findings)
        case stateLimit(graph: StateGraph, findings: Findings)
        case noInitialStates
    }

    enum Phase: String, CaseIterable, Sendable {
        case idle, admitting, expanding, done
    }

    /// The most states the check admits, how many goals and invariants the author's model has, whether a view
    /// decides which states are the same, how many fields a global freeze watches, and whether a stop later in the
    /// level of the first finding leads instead of it.
    let budget: Int
    let goals: Int
    let invariants: Int
    let usesView: Bool
    let frozenFields: Int
    let shorterStops: Bool
    let stopOnViolation: Bool
    let stopOnReachability: Bool
    let retainGraph: Bool

    @Owned private(set) var exploration: ExplorationControl
    @Owned private(set) var arrival: ArrivalReview

    private(set) var phase: Phase = .idle
    /// The budget is full and the arrival that found it so is not yet reported.
    private(set) var limited = false
    /// The graph so far: the initial states, and for each expanded state the end of its moves in `targets`.
    private(set) var initial: [Int] = []
    private(set) var offsets: [Int] = [0]
    private(set) var targets: [Int] = []
    /// The goals some arrival has met so far. A goal past the end of `reached` has not been met.
    private(set) var reached = GoalSet(members: [])
    /// For each watched field, the level where it first held the freeze's goal, or zero. A field past the end has none.
    private(set) var firstHits: [Int] = []
    /// Some move from the source being expanded was not frozen.
    private(set) var unfrozenMove = false
    /// The source being expanded has had an arrival.
    private(set) var moved = false
    /// A failed evaluation prevents a source with no successful move from proving deadlock.
    private(set) var sourceFailed = false
    /// What was found so far, as `Findings` says. `window`: the last source of the first finding's level, while a
    /// stop there could lead instead of it; zero otherwise. `stopLeads`: the first stop came before any finding.
    private(set) var sources: [Int] = []
    private(set) var firstBreaks: [Int] = []
    private(set) var stop = 0
    private(set) var stopLeads = false
    private(set) var shorterStop = 0
    private(set) var window = 0
    /// The budget ran out inside the first finding's level: nothing more is admitted, and the rest of the level is
    /// still asked whether it stops.
    private(set) var full = false
    /// An arrival past the budget, not yet decided: the step that brought it may still record it as the first finding,
    /// which opens its level's window (`reportLimit` decides once it has).
    private(set) var overBudget = false

    init(budget: Int, goals: Int, invariants: Int, usesView: Bool, frozenFields: Int, shorterStops: Bool,
         stopOnViolation: Bool, stopOnReachability: Bool, retainGraph: Bool) {
        self.budget = budget
        self.goals = goals
        self.invariants = invariants
        self.usesView = usesView
        self.frozenFields = frozenFields
        self.shorterStops = shorterStops
        self.stopOnViolation = stopOnViolation
        self.stopOnReachability = stopOnReachability
        self.retainGraph = retainGraph
        exploration = ExplorationControl(budget: budget)
        arrival = ArrivalReview(usesView: usesView, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability)
    }

    @Action mutating func start() throws {
        try #when(phase == .idle)
        phase = .admitting
        outputs.initialStates()
    }

    /// An initial state, or a successor of the state being expanded, arrives. `changed` and `containsGoal` say, for
    /// each watched field, whether the move changes it and whether it now holds the freeze's goal. A successor that
    /// changes a field frozen at an earlier level is frozen; any other move records the fields it first brings the
    /// goal to. `permitted`: the action constraint allows the move.
    @Action mutating func arrive(@In([FieldSet(members: []), FieldSet(members: [false]), FieldSet(members: [true])]) changed: FieldSet,
                                 @In([FieldSet(members: []), FieldSet(members: [false]), FieldSet(members: [true])]) containsGoal: FieldSet,
                                 @In([false, true]) permitted: Bool) throws {
        try #when(phase == .admitting || (phase == .expanding && exploration.visiting && !exploration.violationHeld))
        try #when(changed.members.count == frozenFields && containsGoal.members.count == frozenFields)
        let successor = phase == .expanding
        let level = exploration.level + 1
        let frozen = successor && !FreezeRules.permits(firstHits: hits, changed: changed.members, level: level)
        if successor { try arrival.arrive(frozen: frozen, permitted: permitted) } else { try arrival.beginInitial() }
        moved = successor
        if successor && !frozen {
            firstHits = FreezeRules.recordedHits(firstHits: hits, containsGoal: containsGoal.members, level: level)
            unfrozenMove = true
        }
        resolveArrival()
    }

    /// Each watched field's first-hit level, zero for none.
    var hits: [Int] { (0..<frozenFields).map { field in field < firstHits.count ? firstHits[field] : 0 } }

    @Action mutating func constraint(@In([false, true]) holds: Bool) throws {
        try arrival.constraint(holds: holds)
        resolveArrival()
    }

    /// `seen`: the state the arrival is, or zero for a new one. Only a state already found can be seen again.
    @Action mutating func identity(@In(0...3) seen: Int, @In([false, true]) moved: Bool) throws {
        try #when(seen >= 0 && seen <= exploration.discovered)
        try arrival.identity(state: seen, moved: moved)
        resolveArrival()
    }

    @Action mutating func reviewMove(@In(1...3) seen: Int) throws {
        try #when(invariants > 0 && seen > 0 && seen <= exploration.discovered)
        try arrival.reviewMove(state: seen)
    }

    @Action mutating func probed() throws {
        try arrival.probed()
        resolveArrival()
    }

    /// The goals the arrival meets. Each one is reached from now on, whatever happens to the arrival.
    @Action mutating func observedGoals(@In([GoalSet(members: [false]), GoalSet(members: [true])]) found: GoalSet) throws {
        try #when(found.members.count == goals)
        try arrival.observedGoal(found: found.members.contains(true))
        reached = GoalSet(members: (0..<goals).map { goal in met.members[goal] || found.members[goal] })
        resolveArrival()
    }

    /// Each goal, and whether some arrival has met it.
    var met: GoalSet {
        GoalSet(members: (0..<goals).map { goal in goal < reached.members.count && reached.members[goal] })
    }

    /// The invariants the arrival breaks. The first arrival to break an invariant is a finding.
    @Action mutating func safety(@In([InvariantSet(members: [false]), InvariantSet(members: [true])]) broken: InvariantSet) throws {
        try #when(broken.members.count == invariants)
        try #when(arrival.phase != .move || (invariants > 0
            && (0..<(invariants - 1)).allSatisfy { claim in !broken.members[claim] }))
        let from = source
        let expanding = phase == .expanding
        try arrival.safety(violation: broken.members.contains(true))
        if breaksNew(broken) {
            sources.append(from)
            firstBreaks = (0..<invariants).map { claim in
                firstBreak(claim) != 0 || !broken.members[claim] ? firstBreak(claim) : sources.count
            }
            if sources.count == 1 && shorterStops && expanding {
                window = exploration.layerEnd
            }
            outputs.found(number: sources.count)
        }
        resolveArrival()
    }

    /// Safety findings at an arrival take precedence over charging that arrival against the budget.
    private mutating func resolveArrival() {
        // The review answers during safety or its temporal probe. Finish after safety has reported the finding.
        if arrival.decision == .violation {
            if phase == .admitting {
                exploration.initialViolation()
            } else {
                exploration.arrivalViolation(lookForShorterStop: shorterStops)
            }
            stopOrAsk()
        } else if arrival.decision == .goal {
            if phase == .admitting { exploration.initialReachability() } else { exploration.successorReachability() }
            finish()
        } else if overBudget {
            overBudget = false
            if exploration.head <= window {
                full = true
                outputs.skipped()
            } else {
                exploration.successorOverBudget()
                phase = .done
                limited = true
            }
        }
        if limited {
            limited = false
            reportBudget()
        }
    }

    private mutating func reportBudget() {
        if retainGraph { outputs.stateLimit(graph: graph, findings: findings) } else { finish() }
    }

    private mutating func finish() {
        phase = .done
        outputs.finished(outcome: exploration.outcome)
    }

    private mutating func stopOrAsk() {
        if exploration.phase == .done {
            finish()
        } else {
            outputs.probeStop(state: StateID(number: exploration.head))
        }
    }

    /// A failed evaluation counts as evidence of a move during this probe, so it cannot establish a stop.
    @Action mutating func checkedStop(@In([false, true]) stopped: Bool) throws {
        try #when(phase == .expanding && exploration.violationHeld)
        if stopped {
            shorterStop = exploration.head
            exploration.successorViolation()
        } else {
            exploration.noStop()
        }
        stopOrAsk()
    }

    /// Record a failed initial alternative or action. If exploration continues, a decisive claim can still win.
    @Action mutating func evaluationFailed(@In([false, true]) stopNow: Bool) throws {
        try #when(arrival.phase == .idle && !exploration.violationHeld)
        try #when(phase == .admitting || (phase == .expanding && exploration.visiting))
        exploration.recordEvaluationFailure()
        sourceFailed = phase == .expanding
        if stopNow {
            if phase == .admitting { exploration.initialEvaluationFailure() } else { exploration.successorEvaluationFailure() }
            finish()
        }
    }

    /// Some invariant in `broken` is broken for the first time.
    func breaksNew(_ broken: InvariantSet) -> Bool {
        (0..<invariants).contains { claim in broken.members[claim] && firstBreak(claim) == 0 }
    }

    /// The finding that first broke invariant `claim` (from zero), or zero.
    func firstBreak(_ claim: Int) -> Int { claim < firstBreaks.count ? firstBreaks[claim] : 0 }

    /// What was found so far.
    var findings: Findings {
        Findings(sources: sources, firstBreaks: (0..<invariants).map { claim in firstBreak(claim) }, stop: stop,
                 lead: stopLeads || shorterStop != 0 ? 0 : (sources.isEmpty ? 0 : 1),
                 leadStop: stopLeads ? stop : shorterStop)
    }

    /// Every initial state has arrived.
    @Action mutating func initialsDone() throws {
        try #when(phase == .admitting && arrival.phase == .idle)
        if exploration.discovered == 0 && exploration.failureRecorded {
            exploration.initialEvaluationFailure()
            finish()
        } else if exploration.discovered == 0 {
            exploration.noInitialStates()
            phase = .done
            outputs.noInitialStates()
        } else {
            exploration.finishAdmission()
            phase = .expanding
            expandNext()
        }
    }

    /// Every successor of the state being expanded has arrived. Whether the author's model is stopped there, a
    /// deadlock, depends on whether it has a move: `stoppedWithMoves` is the answer if some move was not frozen, and
    /// `stoppedWithout` if none was. A stop with no move at all, later in the first finding's level, leads instead
    /// of the finding.
    @Action mutating func expanded(@In([false, true]) stoppedWithMoves: Bool,
                                   @In([false, true]) stoppedWithout: Bool) throws {
        try #when(phase == .expanding && exploration.visiting && arrival.phase == .idle && !exploration.violationHeld)
        let stops = !sourceFailed && (unfrozenMove ? stoppedWithMoves : stoppedWithout)
        if stops && stop == 0 {
            stop = exploration.head
            stopLeads = sources.isEmpty
        }
        if stops && !moved && stoppedWithout && shorterStop == 0 && exploration.head <= window {
            shorterStop = exploration.head
        }
        if stops && stopOnViolation {
            exploration.successorViolation()
            finish()
        } else {
            exploration.finishSource()
            if retainGraph { offsets.append(targets.count) }
            expandNext()
        }
    }

    /// The graph so far. States not yet expanded have no moves.
    var graph: StateGraph {
        StateGraph(count: exploration.discovered,
                   offsets: offsets + Array(repeating: targets.count, count: exploration.discovered + 1 - offsets.count),
                   targets: targets, initial: initial)
    }

    private mutating func expandNext() {
        if full && exploration.head >= window {
            exploration.successorOverBudget()
            phase = .done
            reportBudget()
        } else {
            expandOn()
        }
    }

    private mutating func expandOn() {
        if exploration.head == exploration.layerEnd && exploration.head < exploration.discovered {
            exploration.startLayer()
        }
        if exploration.head < exploration.layerEnd {
            exploration.takeSource()
            unfrozenMove = false
            moved = false
            sourceFailed = false
            outputs.expand(state: StateID(number: exploration.head))
        } else {
            if exploration.failureRecorded { exploration.exhaustAfterFailure() } else { exploration.exhaust() }
            phase = .done
            if retainGraph && !exploration.failureRecorded {
                outputs.explored(graph: graph, findings: findings)
            } else {
                finish()
            }
        }
    }

    /// The state the arrival comes from: the one being expanded, or none for an initial state.
    private var source: Int { phase == .admitting ? 0 : exploration.head }

    @Outputs(of: \Self.arrival)
    private mutating func reviewed(_ output: ArrivalReview.Output) {
        let initialArrival = phase == .admitting
        switch output {
        case .checkConstraint: outputs.checkConstraint()
        case .lookUpIdentity: outputs.lookUpIdentity()
        case .probeTemporal: outputs.probeTemporal()
        case .reachability: outputs.reachability()
        case .invariants: outputs.invariants()
        case .temporal: outputs.temporal()
        case .skip: outputs.skipped()
        case .retain(let state):
            if retainGraph && !initialArrival { targets.append(state) }
            outputs.retained()
        case .admit:
            if exploration.discovered >= budget && !initialArrival && exploration.head <= window {
                // Inside the first finding's level: the arrival is not kept, and the level goes on.
                full = true
                outputs.skipped()
            } else if exploration.discovered >= budget && !initialArrival {
                overBudget = true
            } else if exploration.discovered >= budget {
                exploration.initialOverBudget()
                phase = .done
                // Said once the step that decided it has recorded what the arrival broke: see `reportLimit`.
                limited = true
            } else {
                if initialArrival { exploration.admitInitial() } else { exploration.discoverSuccessor() }
                let admitted = exploration.discovered
                if retainGraph {
                    if initialArrival { initial.append(admitted) } else { targets.append(admitted) }
                }
                outputs.admitted(state: StateID(number: admitted))
            }
        case .violation, .goal:
            // resolveArrival reports the decision after the finding.
            break
        }
    }

    @Invariant var streamsWithoutEdges: Bool {
        retainGraph || (targets.isEmpty && initial.isEmpty && offsets.count == 1)
    }

    /// Exploring is over exactly when the exploration has an outcome.
    @Invariant var endsWithTheExploration: Bool { (phase == .done) == (exploration.phase == .done) }

    /// Only one arrival is reviewed at a time, and only while states arrive.
    @Invariant var reviewsOnlyArrivals: Bool {
        arrival.phase == .idle || phase == .admitting || (phase == .expanding && exploration.visiting)
    }
}
