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
        case expand(state: Int)
        case checkConstraint, lookUpIdentity, probeTemporal, reachability, invariants, temporal
        /// What happened to the arrival. A new state takes the next number.
        case admitted(state: Int)
        case retained, skipped
        /// The end of exploring, with the graph explored so far.
        /// [dent] A graph is `offsets`, `targets` and `initial` until shared types work in engine models.
        case explored(offsets: [Int], targets: [Int], initial: [Int])
        case broken(at: Int, offsets: [Int], targets: [Int], initial: [Int])
        case goal(at: Int, offsets: [Int], targets: [Int], initial: [Int])
        case deadlock(at: Int, offsets: [Int], targets: [Int], initial: [Int])
        case stateLimit(offsets: [Int], targets: [Int], initial: [Int])
        case noInitialStates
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
    /// The state a seen arrival is, as the outer edge looked it up.
    private(set) var target: Int = 0
    /// The graph so far: the initial states, and for each expanded state the end of its moves in `targets`.
    private(set) var initial: [Int] = []
    private(set) var offsets: [Int] = [0]
    private(set) var targets: [Int] = []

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

    /// `seen`: the state the arrival is, or zero for a new one.
    @Action mutating func identity(@In(0...3) seen: Int, @In([false, true]) moved: Bool) throws {
        try arrival.identity(seen: seen > 0, moved: moved)
        target = seen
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
            phase = .done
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
            phase = .done
            outputs.deadlock(at: exploration.head, offsets: allOffsets, targets: targets, initial: initial)
        } else {
            try exploration.finishSource()
            offsets.append(targets.count)
            try expandNext()
        }
    }

    /// The graph's offsets so far. States not yet expanded have no moves.
    var allOffsets: [Int] {
        offsets + Array(repeating: targets.count, count: exploration.discovered + 1 - offsets.count)
    }

    private mutating func expandNext() throws {
        if exploration.head == exploration.layerEnd && exploration.head < exploration.discovered {
            try exploration.startLayer()
        }
        if exploration.head < exploration.layerEnd {
            try exploration.takeSource()
            outputs.expand(state: exploration.head)
        } else {
            try exploration.exhaust()
            phase = .done
            outputs.explored(offsets: allOffsets, targets: targets, initial: initial)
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
        case .retain:
            if !initialArrival { targets.append(target) }
            outputs.retained()
        case .admit:
            if !ExplorationControl.hasRoom(discovered: exploration.discovered, budget: budget) {
                if initialArrival { try exploration.initialOverBudget() } else { try exploration.successorOverBudget() }
                phase = .done
                outputs.stateLimit(offsets: allOffsets, targets: targets, initial: initial)
            } else {
                if initialArrival { try exploration.admitInitial() } else { try exploration.discoverSuccessor() }
                let admitted = exploration.discovered
                if initialArrival { initial.append(admitted) } else { targets.append(admitted) }
                outputs.admitted(state: admitted)
            }
        case .violation:
            if initialArrival { try exploration.initialViolation() } else { try exploration.successorViolation() }
            phase = .done
            outputs.broken(at: source, offsets: allOffsets, targets: targets, initial: initial)
        case .goal:
            if initialArrival { try exploration.initialReachability() } else { try exploration.successorReachability() }
            phase = .done
            outputs.goal(at: source, offsets: allOffsets, targets: targets, initial: initial)
        }
    }

    /// Exploring is over exactly when the exploration has an outcome.
    @Invariant var endsWithTheExploration: Bool { (phase == .done) == (exploration.phase == .done) }

    /// Only one arrival is reviewed at a time, and only while states arrive.
    @Invariant var reviewsOnlyArrivals: Bool {
        arrival.phase == .idle || phase == .admitting || (phase == .expanding && exploration.visiting)
    }
}
