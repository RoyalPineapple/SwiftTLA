import SwiftTLA
import SwiftTLAMacros

/// The control state of breadth-first exploration: admission of initial states, layers,
/// expansion of one source at a time, the state budget, and the terminal outcomes.
///
/// The model owns order and termination only. Which successor is new, which check fails and
/// what a snapshot hashes to are answers the driver supplies by choosing the action.
@Fair
@TLAModel
struct ExplorationControl {
    enum Phase: String, CaseIterable, Sendable { case admitting, expanding, done }
    enum Outcome: String, CaseIterable, Sendable {
        case running, exhausted, violation, reachability, evaluationFailure, stateLimit, noInitialStates
    }

    /// The most states a run may insert. A check instance binds a small value; the driver binds its own.
    let budget: Int

    private(set) var phase: Phase = .admitting
    private(set) var outcome: Outcome = .running
    /// States inserted so far. Each has an id below this count.
    private(set) var discovered: Int = 0
    /// The next state to expand.
    private(set) var head: Int = 0
    /// One past the last state of the current layer.
    private(set) var layerEnd: Int = 0
    /// Layers started. Initial states are at level one.
    private(set) var level: Int = 0
    /// A source has been taken and its successors are being visited.
    private(set) var visiting: Bool = false
    /// An evaluation failure was recorded and the run went on. It decides how an exhausted run ends.
    private(set) var failureRecorded: Bool = false

    @Assumption var positiveBudget: Bool { budget > 0 }

    @Action mutating func admitInitial() throws {
        try #when(phase == .admitting && discovered < budget)
        discovered += 1
    }

    @Action mutating func initialOverBudget() throws {
        try #when(phase == .admitting && discovered == budget)
        phase = .done
        outcome = .stateLimit
    }

    @Action mutating func initialViolation() throws {
        try #when(phase == .admitting)
        phase = .done
        outcome = .violation
    }

    @Action mutating func initialReachability() throws {
        try #when(phase == .admitting)
        phase = .done
        outcome = .reachability
    }

    @Action mutating func initialEvaluationFailure() throws {
        try #when(phase == .admitting)
        phase = .done
        outcome = .evaluationFailure
    }

    @Action mutating func finishAdmission() throws {
        try #when(phase == .admitting && discovered > 0)
        phase = .expanding
    }

    @Action mutating func noInitialStates() throws {
        try #when(phase == .admitting && discovered == 0)
        phase = .done
        outcome = .noInitialStates
    }

    @Action mutating func startLayer() throws {
        try #when(phase == .expanding && !visiting
            && head == layerEnd && head < discovered)
        level += 1
        layerEnd = discovered
    }

    @Action mutating func takeSource() throws {
        try #when(phase == .expanding && !visiting && head < layerEnd)
        head += 1
        visiting = true
    }

    @Action mutating func discoverSuccessor() throws {
        try #when(phase == .expanding && visiting && discovered < budget)
        discovered += 1
    }

    @Action mutating func successorOverBudget() throws {
        try #when(phase == .expanding && visiting && discovered == budget)
        phase = .done
        outcome = .stateLimit
        visiting = false
    }

    @Action mutating func successorViolation() throws {
        try #when(phase == .expanding && visiting)
        phase = .done
        outcome = .violation
        visiting = false
    }

    @Action mutating func successorReachability() throws {
        try #when(phase == .expanding && visiting)
        phase = .done
        outcome = .reachability
        visiting = false
    }

    @Action mutating func successorEvaluationFailure() throws {
        try #when(phase == .expanding && visiting)
        phase = .done
        outcome = .evaluationFailure
        visiting = false
    }

    @Action mutating func recordEvaluationFailure() throws {
        try #when(phase != .done && !failureRecorded)
        failureRecorded = true
    }

    @Action mutating func finishSource() throws {
        try #when(phase == .expanding && visiting)
        visiting = false
    }

    @Action mutating func exhaust() throws {
        try #when(phase == .expanding && !visiting && head == discovered
            && !failureRecorded)
        phase = .done
        outcome = .exhausted
    }

    @Action mutating func exhaustAfterFailure() throws {
        try #when(phase == .expanding && !visiting
            && head == discovered && failureRecorded)
        phase = .done
        outcome = .evaluationFailure
    }

    @Invariant var ordered: Bool {
        head <= layerEnd && layerEnd <= discovered && discovered <= budget
    }

    @Invariant var doneHasOutcome: Bool {
        (phase == .done) == (outcome != .running)
    }

    @Invariant var everyLayerIsNonempty: Bool {
        level <= discovered
    }

    @Invariant var exhaustedMeansNothingPending: Bool {
        outcome != .exhausted || head == discovered
    }

    @Invariant var exhaustedMeansNoRecordedFailure: Bool {
        outcome != .exhausted || !failureRecorded
    }

    @Invariant var visitingOnlyWhileExpanding: Bool {
        !visiting || phase == .expanding
    }

    // Every run ends: each action moves the run forward within its budget, and until the run is done some action
    // that changes the state is enabled.
    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
