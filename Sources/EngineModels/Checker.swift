import SwiftTLA
import SwiftTLAMacros

/// A breadth-first check of an author's model, made of the engine's own models.
///
/// Out loud: ask for the initial states and review each one as it arrives. Then take the states in the order they
/// were found. For each one, ask for its successors and review each of them. A new state that passes is admitted and
/// waits its turn. A state with nowhere to go is a deadlock. The check ends at the first violation, goal, deadlock or
/// full budget, or when every admitted state has been expanded.
///
/// `ExplorationControl` keeps the order and the budget. `ArrivalReview` decides what happens to each arrival, and asks
/// its questions through this model. The outer edge runs the author's model, keeps the seen table and the states, and
/// answers the questions; it decides nothing.
@TLAModel
struct Checker {
    @Outputs enum Output: Hashable, Sendable {
        /// Questions for the outer edge.
        case initialStates
        case expand(state: StateID)
        case checkConstraint, lookUpIdentity, probeTemporal, reachability, invariants, temporal
        /// What happened to the arrival. A new state takes the next id.
        case admitted(state: StateID)
        case retained, skipped
        /// The end of the check.
        case exhausted, violation, goal, deadlock, stateLimit, noInitialStates
    }

    enum Phase: String, CaseIterable, Sendable {
        case idle, admitting, expanding, done
    }

    /// The most states the check admits, and whether a violation or a goal ends it.
    let budget: Int
    let stopOnViolation: Bool
    let stopOnReachability: Bool

    @Owned private(set) var exploration: ExplorationControl
    @Owned private(set) var arrival: ArrivalReview

    private(set) var phase: Phase = .idle

    init(budget: Int, stopOnViolation: Bool, stopOnReachability: Bool) {
        self.budget = budget
        self.stopOnViolation = stopOnViolation
        self.stopOnReachability = stopOnReachability
        exploration = ExplorationControl(budget: budget)
        arrival = ArrivalReview(usesView: false, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability)
    }

    @Action mutating func start() throws {
        try #when(phase == .idle)
        phase = .admitting
        outputs.initialStates()
    }

    /// An initial state, or a successor of the state being expanded, arrives.
    @Action mutating func arrive(@In([false, true]) frozen: Bool, @In([false, true]) permitted: Bool) throws {
        try #when(phase == .admitting || (phase == .expanding && exploration.visiting))
        try arrival.arrive(frozen: frozen, permitted: permitted)
    }

    @Action mutating func constraint(@In([false, true]) holds: Bool) throws {
        try arrival.constraint(holds: holds)
    }

    @Action mutating func identity(@In([false, true]) seen: Bool, @In([false, true]) moved: Bool) throws {
        try arrival.identity(seen: seen, moved: moved)
    }

    @Action mutating func probed() throws {
        try arrival.probed()
    }

    @Action mutating func observedGoal(@In([false, true]) found: Bool) throws {
        try arrival.observedGoal(found: found)
    }

    @Action mutating func safety(@In([false, true]) violation: Bool) throws {
        try arrival.safety(violation: violation)
    }

    /// Every initial state has arrived.
    @Action mutating func initialsDone() throws {
        try #when(phase == .admitting && arrival.phase == .idle)
        if exploration.discovered == 0 {
            try exploration.noInitialStates()
            finish()
            outputs.noInitialStates()
        } else {
            try exploration.finishAdmission()
            phase = .expanding
            try expandNext()
        }
    }

    /// Every successor of the state being expanded has arrived. `stopped`: it has none, and the author's model is
    /// stopped there, so it is a deadlock.
    @Action mutating func expanded(@In([false, true]) stopped: Bool) throws {
        try #when(phase == .expanding && exploration.visiting && arrival.phase == .idle)
        if stopped {
            try exploration.successorViolation()
            finish()
            outputs.deadlock()
        } else {
            try exploration.finishSource()
            try expandNext()
        }
    }

    private mutating func expandNext() throws {
        if exploration.head == exploration.layerEnd && exploration.head < exploration.discovered {
            try exploration.startLayer()
        }
        if exploration.head < exploration.layerEnd {
            try exploration.takeSource()
            outputs.expand(state: StateID(number: exploration.head))
        } else {
            try exploration.exhaust()
            finish()
            outputs.exhausted()
        }
    }

    private mutating func finish() {
        phase = .done
    }

    @Outputs(of: \Self.arrival)
    private mutating func reviewed(_ output: ArrivalReview.Output) throws {
        let initial = phase == .admitting
        switch output {
        case .checkConstraint: outputs.checkConstraint()
        case .lookUpIdentity: outputs.lookUpIdentity()
        case .probeTemporal: outputs.probeTemporal()
        case .reachability: outputs.reachability()
        case .invariants: outputs.invariants()
        case .temporal: outputs.temporal()
        case .skip: outputs.skipped()
        case .retain: outputs.retained()
        case .admit:
            if !ExplorationControl.hasRoom(discovered: exploration.discovered, budget: budget) {
                if initial { try exploration.initialOverBudget() } else { try exploration.successorOverBudget() }
                finish()
                outputs.stateLimit()
            } else {
                if initial { try exploration.admitInitial() } else { try exploration.discoverSuccessor() }
                outputs.admitted(state: StateID(number: exploration.discovered))
            }
        case .violation:
            if initial { try exploration.initialViolation() } else { try exploration.successorViolation() }
            finish()
            outputs.violation()
        case .goal:
            if initial { try exploration.initialReachability() } else { try exploration.successorReachability() }
            finish()
            outputs.goal()
        }
    }

    /// The check is over exactly when the exploration has an outcome.
    @Invariant var endsWithTheExploration: Bool { (phase == .done) == (exploration.phase == .done) }

    /// Only one arrival is reviewed at a time, and only while states arrive.
    @Invariant var reviewsOnlyArrivals: Bool {
        arrival.phase == .idle || phase == .admitting || (phase == .expanding && exploration.visiting)
    }
}
