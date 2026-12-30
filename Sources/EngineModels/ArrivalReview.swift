import SwiftTLA
import SwiftTLAMacros

/// What happens to one successor the explorer arrives at: skipped, kept as an edge to a state already seen, admitted
/// as a new state, or the end of the search with a violation or a goal.
///
/// Out loud: a frozen successor is skipped. One the action constraint excludes is checked at the boundary and
/// skipped. With a view, the state constraint comes first. Then its identity: a state seen before keeps its edge, and
/// a view that moved it to another representative probes temporal safety first. Anything else has its claims
/// reviewed, and is admitted only if no constraint excludes it.
///
/// The driver answers each question by running the authored model. ArrivalReview asks the questions in order
/// and uses ClaimReview to decide whether to retain the arrival, admit it or stop.
@TLAModel
struct ArrivalReview {
    @Outputs enum Output: Hashable, Sendable {
        /// Questions for the checker.
        case checkConstraint, lookUpIdentity, probeTemporal, reachability, invariants, temporal
        /// The decision.
        case skip, retain(state: Int), admit, violation, goal
    }

    enum Phase: String, CaseIterable, Sendable {
        case idle, boundary, identity, probing, admission, claims, move
    }

    enum Decision: String, CaseIterable, Sendable {
        case none, skip, retain, admit, violation, goal
    }

    /// Whether the check uses a view, so the state constraint runs before identity.
    let usesView: Bool
    /// Whether a violation or a goal ends the search.
    let stopOnViolation: Bool
    let stopOnReachability: Bool

    @Owned private(set) var review = ClaimReview()

    private(set) var phase: Phase = .idle
    /// A constraint excludes this successor: its claims are checked, and then it is skipped.
    private(set) var excluded = false
    /// An initial state is being reviewed.
    private(set) var initial = false
    /// The identity was seen before, and whether this arrival moved to another representative.
    var known: Bool { seenState > 0 }
    private(set) var redirected = false
    private(set) var decision: Decision = .none
    /// The state a seen arrival is.
    private(set) var seenState: Int = 0

    init(usesView: Bool, stopOnViolation: Bool, stopOnReachability: Bool) {
        self.usesView = usesView
        self.stopOnViolation = stopOnViolation
        self.stopOnReachability = stopOnReachability
    }

    /// Initial states always answer the constraint first. With no view, even a repeated start
    /// answers the claims before the seen table is consulted.
    @Action mutating func beginInitial() throws {
        try #when(phase == .idle)
        reset(excluded: false)
        initial = true
        phase = .boundary
        outputs.checkConstraint()
    }

    /// A successor arrives. `frozen`: a global freeze forbids the move. `permitted`: the action constraint allows it.
    @Action mutating func arrive(@In([false, true]) frozen: Bool, @In([false, true]) permitted: Bool) throws {
        try #when(phase == .idle)
        if frozen {
            reset(excluded: false)
            decide(.skip)
        } else if !permitted {
            try startReview(excluded: true, redirected: false)
            reset(excluded: true)
        } else if usesView {
            reset(excluded: false)
            phase = .boundary
            outputs.checkConstraint()
        } else {
            reset(excluded: false)
            phase = .identity
            outputs.lookUpIdentity()
        }
    }

    /// The state constraint's answer: before identity with a view, after it without one.
    @Action mutating func constraint(@In([false, true]) holds: Bool) throws {
        try #when(phase == .boundary || phase == .admission)
        if phase == .boundary && holds && (!initial || usesView) {
            phase = .identity
            outputs.lookUpIdentity()
        } else {
            try startReview(excluded: !holds, redirected: redirected)
            excluded = !holds
        }
    }

    /// Whether the identity was seen before, and whether a view moved it to another representative.
    /// `state`: the state the arrival is, or zero for a new one.
    @Action mutating func identity(@In(0...3) state: Int, @In([false, true]) moved: Bool) throws {
        try #when(phase == .identity)
        let seen = state > 0
        if seen && !moved {
            seenState = state
            decide(.retain)
        } else if seen && (usesView || initial) {
            seenState = state
            redirected = true
            phase = .probing
            outputs.probeTemporal()
        } else if initial && !usesView {
            decide(.admit)
        } else if usesView {
            // The review can say no, so it starts before anything changes.
            try startReview(excluded: false, redirected: false)
            seenState = state
        } else {
            seenState = state
            redirected = seen && moved
            phase = .admission
            outputs.checkConstraint()
        }
    }

    /// The state has already answered its own claims. Its new incoming edge has not.
    @Action mutating func reviewMove(@In(1...3) state: Int) throws {
        try #when(phase == .identity && !initial && stopOnViolation && state > 0)
        seenState = state
        phase = .move
        outputs.invariants()
    }

    /// The temporal safety probe asked by a moved identity, or by the claim review.
    @Action mutating func probed(@In([false, true]) violation: Bool) throws {
        try #when(phase == .probing || phase == .claims)
        if phase == .probing {
            decide(violation && stopOnViolation ? .violation : .retain)
        } else {
            try review.probed(violation: violation)
        }
    }

    @Action mutating func observedGoal(@In([false, true]) found: Bool) throws {
        try #when(phase == .claims)
        try review.observedGoal(found: found)
    }

    @Action mutating func safety(@In([false, true]) violation: Bool) throws {
        try #when(phase == .claims || phase == .move)
        if phase == .move {
            decide(violation ? .violation : .retain)
        } else {
            try review.safety(violation: violation)
        }
    }

    /// Asks the claim review to start. It is called before this model writes anything in the step, because the
    /// review can refuse.
    private mutating func startReview(excluded: Bool, redirected: Bool) throws {
        try review.begin(excluded: excluded, redirected: redirected, violations: stopOnViolation,
                         goals: stopOnReachability)
        phase = .claims
    }

    /// Forgets the last arrival: what was known about it and what was decided.
    private mutating func reset(excluded: Bool) {
        initial = false
        decision = .none
        seenState = 0
        redirected = false
        self.excluded = excluded
    }

    private mutating func decide(_ answer: Decision) {
        phase = .idle
        decision = answer
        switch answer {
        case .skip: outputs.skip()
        case .retain: outputs.retain(state: seenState)
        case .admit: outputs.admit()
        case .violation: outputs.violation()
        case .goal: outputs.goal()
        case .none: break
        }
    }

    @Outputs(of: \Self.review)
    private mutating func reviewed(_ output: ClaimReview.Output) {
        switch output {
        case .reachability: outputs.reachability()
        case .invariants: outputs.invariants()
        case .temporal: outputs.temporal()
        case .violation: decide(.violation)
        case .goal: decide(.goal)
        case .keepGoing:
            if initial && !usesView && !excluded {
                phase = .identity
                outputs.lookUpIdentity()
            } else {
                decide(excluded ? .skip : (known ? .retain : .admit))
            }
        }
    }

    /// Only a new state that no constraint excludes is admitted.
    @Invariant var admitsOnlyNewIncludedStates: Bool { decision != .admit || (!excluded && !known) }

    /// An edge is kept only to a state seen before, and never past a constraint.
    @Invariant var retainsOnlyKnownStates: Bool { decision != .retain || (known && !excluded) }

    /// The claims are under review exactly while this model waits for their answers.
    @Invariant var reviewsOnlyInClaims: Bool { (phase == .claims) == (review.inspection.phase != .idle) }

    /// An initial state or a view may redirect an arrival to another concrete representative.
    @Invariant var probesOnlyRedirects: Bool { phase != .probing || ((initial || usesView) && redirected) }
}
