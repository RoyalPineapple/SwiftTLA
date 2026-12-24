import SwiftTLA
import SwiftTLAMacros

/// Controls the order of a breadth-first search of the states that an authored machine can reach.
///
/// ## Why this matters
///
/// A breadth-first search visits all states at one distance from the initial states before it visits the next distance.
/// For example, the initial state is at level one. Its new successors are at level two, and their new successors are at level three.
/// This order gives shortest paths from the initial states and keeps the search budget consistent with the number of admitted states.
///
/// `MachineValidation.swift` uses the generated `ExplorationControl.Machine` for this search. `ExplorationPrefix` uses it when replay needs an initial part of a search.
/// The driver owns the Swift machine objects, the identity table, the property results and the actual successors.
/// The model decides which search step can occur next. Admission and boundary decisions use `AdmissionPolicy`.
///
/// ## State and indexing
///
/// `budget` is the maximum permitted number of distinct admitted states.
/// `discovered` is the number of admitted states. Their IDs begin at zero, so the next ID equals `discovered`.
/// `head` counts the sources already selected for expansion. The next source ID equals `head`.
/// `layerStart` is the first source ID of the current level. `layerEnd` is one past its last source ID.
/// `level` is the number of levels that have started. Zero means that expansion has not begun.
/// `visiting` means the driver currently visits the successors of the source it just selected.
/// `failureRecorded` means that an evaluation failure occurred but the search continued.
///
/// ## Search steps
///
/// - The initial states enter during `.admitting`. `admitInitial` increments the count and `finishAdmission` requires at least one admitted state.
/// - `startLayer` sets the current level boundary to the states already discovered. A later discovery cannot extend this boundary.
/// - `takeSource` advances `head` and starts a successor visit. Only one source can be active at a time.
/// - `discoverSuccessor` admits a new successor and increments the count. `finishSource` ends the visit of that source.
/// - Once `head` reaches `layerEnd`, the next level can start if unexpanded states remain.
/// - If every admitted state has been expanded, `exhaust` or `exhaustAfterFailure` produces the terminal result.
///
/// A violation, a reachability finding, or an evaluation failure can stop the run early. Admission stops at the budget, and a search with no initial states cannot start expansion.
/// The driver reports the appropriate observation to the model. The action guards reject a transition out of order.
///
/// ## What the invariants check
///
/// The invariants check the ordering of source and level boundaries and the state budget. They also check that a visiting source belongs to a nonempty active level.
/// A state-limit outcome requires a full budget. A no-initial-states outcome requires zero admissions. An exhausted result requires that no source remains pending.
/// `exhaustedMeansNoRecordedFailure` distinguishes normal exhaustion from an earlier evaluation failure. The terminal state cannot have an active source.
/// With `@Fair`, `terminates` requires that every run of the bounded control model eventually ends. The driver supplies every external observation.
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
    /// First source of the current layer, and one past its last source.
    private(set) var layerStart: Int = 0
    private(set) var layerEnd: Int = 0
    /// Layers started. Initial states are at level one.
    private(set) var level: Int = 0
    /// A source has been taken and its successors are being visited.
    private(set) var visiting: Bool = false
    /// An evaluation failure was recorded and the run went on. It decides how an exhausted run ends.
    private(set) var failureRecorded: Bool = false
    /// A violation at an arrival waits while the rest of its level is checked for a stop.
    private(set) var violationHeld: Bool = false

    static func hasRoom(discovered: Int, budget: Int) -> Bool { discovered < budget }

    @Assumption var positiveBudget: Bool { budget > 0 }

    @Action mutating func admitInitial() throws {
        try #when(phase == .admitting && Self.hasRoom(discovered: discovered, budget: budget))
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
        try #when(phase == .expanding && !visiting && !violationHeld
            && head == layerEnd && head < discovered)
        level += 1
        layerStart = head
        layerEnd = discovered
    }

    @Action mutating func takeSource() throws {
        try #when(phase == .expanding && !visiting && head < layerEnd)
        head += 1
        visiting = true
    }

    @Action mutating func discoverSuccessor() throws {
        try #when(phase == .expanding && visiting && !violationHeld && Self.hasRoom(discovered: discovered, budget: budget))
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

    /// A successor broke a claim. A violation at an arrival has one more move than a stop at a source of the same
    /// level, so when the check asks for the shorter finding and sources of the level remain, the violation waits
    /// and the next source is taken to be checked for a stop.
    @Action mutating func arrivalViolation(@In([false, true]) lookForShorterStop: Bool) throws {
        try #when(phase == .expanding && visiting && !violationHeld)
        if lookForShorterStop && head < layerEnd {
            violationHeld = true
            head += 1
        } else {
            phase = .done
            outcome = .violation
            visiting = false
        }
    }

    /// The source checked while a violation waits does not stop. The next source of the level is taken, or, when
    /// none remains, the violation is the finding.
    @Action mutating func noStop() throws {
        try #when(phase == .expanding && visiting && violationHeld)
        if head < layerEnd {
            head += 1
        } else {
            phase = .done
            outcome = .violation
            visiting = false
        }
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
        try #when(phase == .expanding && !visiting && !violationHeld && head == discovered
            && !failureRecorded)
        phase = .done
        outcome = .exhausted
    }

    @Action mutating func exhaustAfterFailure() throws {
        try #when(phase == .expanding && !visiting && !violationHeld
            && head == discovered && failureRecorded)
        phase = .done
        outcome = .evaluationFailure
    }

    @Invariant var ordered: Bool {
        head >= 0 && layerStart >= 0 && level >= 0 && layerStart <= head
            && head <= layerEnd && layerEnd <= discovered && discovered <= budget
    }

    /// A waiting violation keeps the search inside its level, and ends it as a violation.
    @Invariant var heldViolationStaysInItsLevel: Bool {
        !violationHeld || (head <= layerEnd && (phase != .done || outcome == .violation))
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
        !visiting || (phase == .expanding && level > 0 && head > layerStart && head <= layerEnd)
    }

    @Invariant var admissionHasNoActiveLayer: Bool {
        phase != .admitting || (head == 0 && layerStart == 0 && layerEnd == 0 && level == 0 && !visiting)
    }

    @Invariant var startedLayerContainsASource: Bool {
        level == 0 ? (head == 0 && layerStart == 0 && layerEnd == 0)
            : (layerStart < layerEnd && level <= layerStart + 1)
    }

    @Invariant var initialAbsenceHasNoAdmissions: Bool {
        outcome != .noInitialStates || (discovered == 0 && head == 0 && level == 0)
    }

    @Invariant var stateLimitRequiresFullBudget: Bool {
        (outcome != .stateLimit || discovered == budget) && Self.hasRoom(discovered: discovered, budget: budget) == (discovered != budget)
    }

    @Invariant var completedSearchHasFinishedLayer: Bool {
        (phase != .done || !visiting) && (outcome != .exhausted || (level > 0 && layerEnd == head))
    }

    // Every run ends: each action moves the run forward within its budget, and until the run is done some action
    // that changes the state is enabled.
    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
