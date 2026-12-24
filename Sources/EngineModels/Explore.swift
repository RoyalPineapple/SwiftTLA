import SwiftTLA
import SwiftTLAMacros

/// Which states can the author's model reach, and does any of them break a safety claim?
///
/// Out loud: ask for the initial states and review each one as it arrives. Then take the states in the order they
/// were found. For each one, ask for its successors and review each of them. A new state that passes is admitted and
/// waits its turn; every kept move is written into the graph. A state with nowhere to go is a deadlock. Exploring ends
/// at the first violation, goal, deadlock or full budget, or when every admitted state has been expanded.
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
        /// Whether the author's model stops at `state`, asked only while a violation waits for a shorter stop.
        case checkStop(state: StateID)
        case checkConstraint, lookUpIdentity, probeTemporal, reachability, invariants, temporal
        /// What happened to the arrival. A new state takes the next number.
        case admitted(state: StateID)
        case retained, skipped
        /// The end of exploring, with the graph explored so far.
        /// A broken claim or a goal is at an arrival from `from`, which is state zero for an initial arrival.
        case explored(graph: StateGraph)
        case broken(from: Int, graph: StateGraph)
        case goal(from: Int, graph: StateGraph)
        case deadlock(at: StateID, graph: StateGraph)
        case stateLimit(graph: StateGraph)
        case noInitialStates
    }

    enum Phase: String, CaseIterable, Sendable {
        case idle, admitting, expanding, done
    }

    /// The most states the check admits, how many goals the author's model has, whether a view decides which
    /// states are the same, how many fields a global freeze watches, whether a stop later in the level of a
    /// violation is reported instead of it, and whether a violation or a goal ends it.
    let budget: Int
    let goals: Int
    let usesView: Bool
    let frozenFields: Int
    let shorterStops: Bool
    let stopOnViolation: Bool
    let stopOnReachability: Bool

    @Owned private(set) var exploration: ExplorationControl
    @Owned private(set) var arrival: ArrivalReview

    private(set) var phase: Phase = .idle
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
    /// The source whose arrival broke a claim, while the rest of its level is checked for a stop.
    private(set) var violationFrom: Int = 0

    init(budget: Int, goals: Int, usesView: Bool, frozenFields: Int, shorterStops: Bool, stopOnViolation: Bool,
         stopOnReachability: Bool) {
        self.budget = budget
        self.goals = goals
        self.usesView = usesView
        self.frozenFields = frozenFields
        self.shorterStops = shorterStops
        self.stopOnViolation = stopOnViolation
        self.stopOnReachability = stopOnReachability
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
        try #when(phase == .admitting || (phase == .expanding && exploration.visiting))
        try #when(changed.members.count == frozenFields && containsGoal.members.count == frozenFields)
        let successor = phase == .expanding
        let level = exploration.level + 1
        let frozen = successor && !FreezeRules.permits(firstHits: hits, changed: changed.members, level: level)
        try arrival.arrive(frozen: frozen, permitted: permitted)
        if successor && !frozen {
            firstHits = FreezeRules.recordedHits(firstHits: hits, containsGoal: containsGoal.members, level: level)
            unfrozenMove = true
        }
    }

    /// Each watched field's first-hit level, zero for none.
    var hits: [Int] { (0..<frozenFields).map { field in field < firstHits.count ? firstHits[field] : 0 } }

    @Action mutating func constraint(@In([false, true]) holds: Bool) throws {
        try arrival.constraint(holds: holds)
    }

    /// `seen`: the state the arrival is, or zero for a new one. Only a state already found can be seen again.
    @Action mutating func identity(@In(0...3) seen: Int, @In([false, true]) moved: Bool) throws {
        try #when(seen <= exploration.discovered)
        try arrival.identity(state: seen, moved: moved)
    }

    @Action mutating func probed() throws {
        try arrival.probed()
    }

    /// The goals the arrival meets. Each one is reached from now on, whatever happens to the arrival.
    @Action mutating func observedGoals(@In([GoalSet(members: [false]), GoalSet(members: [true])]) found: GoalSet) throws {
        try #when(found.members.count == goals)
        try arrival.observedGoal(found: found.members.contains(true))
        reached = GoalSet(members: (0..<goals).map { goal in met.members[goal] || found.members[goal] })
    }

    /// Each goal, and whether some arrival has met it.
    var met: GoalSet {
        GoalSet(members: (0..<goals).map { goal in goal < reached.members.count && reached.members[goal] })
    }

    @Action mutating func safety(@In([false, true]) violation: Bool) throws {
        try arrival.safety(violation: violation)
    }

    /// Every initial state has arrived.
    @Action mutating func initialsDone() throws {
        try #when(phase == .admitting && arrival.phase == .idle)
        if exploration.discovered == 0 {
            try exploration.noInitialStates()
            phase = .done
            outputs.noInitialStates()
        } else {
            try exploration.finishAdmission()
            phase = .expanding
            try expandNext()
        }
    }

    /// Every successor of the state being expanded has arrived. Whether the author's model is stopped there, a
    /// deadlock, depends on whether it has a move: `stoppedWithMoves` is the answer if some move was not frozen, and
    /// `stoppedWithout` if none was.
    @Action mutating func expanded(@In([false, true]) stoppedWithMoves: Bool,
                                   @In([false, true]) stoppedWithout: Bool) throws {
        try #when(phase == .expanding && exploration.visiting && arrival.phase == .idle)
        if unfrozenMove ? stoppedWithMoves : stoppedWithout {
            try exploration.successorViolation()
            phase = .done
            outputs.deadlock(at: StateID(number: exploration.head), graph: graph)
        } else {
            try exploration.finishSource()
            offsets.append(targets.count)
            try expandNext()
        }
    }

    /// Whether the author's model stops at the source asked about while a violation waits. A stop is the shorter
    /// finding; without one the next source of the level is asked, and at the level's end the violation stands.
    @Action mutating func stop(@In([false, true]) found: Bool) throws {
        try #when(phase == .expanding && exploration.violationHeld && exploration.visiting)
        if found {
            try exploration.successorViolation()
            phase = .done
            outputs.deadlock(at: StateID(number: exploration.head), graph: graph)
        } else {
            try exploration.noStop()
            checkNextStop()
        }
    }

    /// While a violation waits: the source to check for a stop, or the violation once none remains.
    private mutating func checkNextStop() {
        if exploration.phase == .done {
            phase = .done
            outputs.broken(from: violationFrom, graph: graph)
        } else {
            outputs.checkStop(state: StateID(number: exploration.head))
        }
    }

    /// The graph so far. States not yet expanded have no moves.
    var graph: StateGraph {
        StateGraph(count: exploration.discovered,
                   offsets: offsets + Array(repeating: targets.count, count: exploration.discovered + 1 - offsets.count),
                   targets: targets, initial: initial)
    }

    private mutating func expandNext() throws {
        if exploration.head == exploration.layerEnd && exploration.head < exploration.discovered {
            try exploration.startLayer()
        }
        if exploration.head < exploration.layerEnd {
            try exploration.takeSource()
            unfrozenMove = false
            outputs.expand(state: StateID(number: exploration.head))
        } else {
            try exploration.exhaust()
            phase = .done
            outputs.explored(graph: graph)
        }
    }

    /// The state the arrival comes from: the one being expanded, or none for an initial state.
    private var source: Int { phase == .admitting ? 0 : exploration.head }

    @Outputs(of: \Self.arrival)
    private mutating func reviewed(_ output: ArrivalReview.Output) throws {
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
            if !initialArrival { targets.append(state) }
            outputs.retained()
        case .admit:
            if !ExplorationControl.hasRoom(discovered: exploration.discovered, budget: budget) {
                if initialArrival { try exploration.initialOverBudget() } else { try exploration.successorOverBudget() }
                phase = .done
                outputs.stateLimit(graph: graph)
            } else {
                if initialArrival { try exploration.admitInitial() } else { try exploration.discoverSuccessor() }
                let admitted = exploration.discovered
                if initialArrival { initial.append(admitted) } else { targets.append(admitted) }
                outputs.admitted(state: StateID(number: admitted))
            }
        case .violation:
            if initialArrival {
                try exploration.initialViolation()
            } else {
                let from = source
                try exploration.arrivalViolation(lookForShorterStop: shorterStops)
                if exploration.violationHeld {
                    violationFrom = from
                    return checkNextStop()
                }
            }
            phase = .done
            outputs.broken(from: source, graph: graph)
        case .goal:
            if initialArrival { try exploration.initialReachability() } else { try exploration.successorReachability() }
            phase = .done
            outputs.goal(from: source, graph: graph)
        }
    }

    /// Exploring is over exactly when the exploration has an outcome.
    @Invariant var endsWithTheExploration: Bool { (phase == .done) == (exploration.phase == .done) }

    /// Only one arrival is reviewed at a time, and only while states arrive.
    @Invariant var reviewsOnlyArrivals: Bool {
        arrival.phase == .idle || phase == .admitting || (phase == .expanding && exploration.visiting)
    }
}
