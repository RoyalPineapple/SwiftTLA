import SwiftTLA
import SwiftTLAMacros

/// Controls a finite number of random walks through an authored machine and reports the first decisive result.
///
/// ## Why this matters
///
/// An exhaustive search tries all reachable possibilities. A simulation samples one possible path at a time.
/// A simulation can expose a counterexample, but an inconclusive walk cannot establish that the other paths satisfy the property.
/// The driver in `MachineSimulation.swift` supplies the random permutation of candidate actions, random ranks within available choices, and the results of actual model evaluations.
///
/// ## Configuration and state
///
/// `traceCount` is the number of requested walks. `maximumDepth` is the maximum number of completed steps per walk. Both values must be positive.
/// `phase` identifies admission, readiness, walking, finishing, reporting, or completion. `outcome` records whether the run returned, failed or had no initial state.
/// `eligible` means that at least one initial state passed its checks and constraint. `tracesDone` counts walks that already have a result, even if the driver has not reported them yet.
/// `depth` counts completed steps in the current walk. The model resets it at the start of each walk.
///
/// `inspection` describes the search through one set of candidate actions. `.searching` means that no decisive candidate has appeared yet.
/// `.selected` identifies an action with an eligible successor. `.violation` identifies a raw property failure.
/// `rawSuccessorSeen` records whether any inspected action yielded a raw successor, including one excluded by a constraint. `observedRawSinceLastStep` independently records the same observation history for the claims.
///
/// ## Admission and step sequence
///
/// The model starts in `.admitting`. The driver tests the initial machines in order and reports either an eligible state, an initial violation, or an evaluation failure.
/// An initial violation produces a result before the first walk starts. If there are no eligible states, the model ends with `.noInitialStates`.
///
/// `startTrace` begins a walk. Within that walk, the driver draws an initial state and shuffles candidate actions with its random source.
/// `sampleIndex` checks that a random zero-based rank names an available candidate. An invalid rank returns `-1`.
/// The model does not generate random numbers or claim that a sample covers the full set of possible walks.
///
/// `inspectAction` receives observations about the next action. A raw violation stops the scan even if that action also has an eligible successor.
/// Otherwise the first action with an eligible successor is selected. An action with neither result leaves the model searching.
/// `step` is possible only for a selection, and counts the completed move. It also resets the observations for the next move.
///
/// If the scan has no selection, the walk ends. The model distinguishes an actual stop that the caller checks as deadlock from the absence of permitted successors.
/// Reaching the configured depth also ends the walk. The model can then request temporal analysis when the selected claims and available fairness evidence permit it.
/// The caller reports evaluation failures to the action for the phase in which the error occurs.
///
/// After an inconclusive walk, `continueRun` starts another walk only if the requested trace budget has room. A finding causes the run to return early.
/// `returnResult` ends the run when the trace budget or a decisive finding requires it.
///
/// ## What the model checks
///
/// The invariants check admission before walking, the positive step and trace bounds, valid result and outcome states, and that inconclusive returns account for every requested trace.
/// The inspection claims check that a raw failure has priority, that a raw observation persists until the next completed step, and that a false deadlock cannot follow a raw successor.
/// Other claims check the helper decisions for rank selection, stop classification, consistent enabledness and the availability of temporal evidence.
/// `terminates` requires the bounded control run to end under `@Fair`. The claims establish the order and meaning of the observed sample. They do not prove that an unexplored state satisfies a property.
@Fair
@TLAModel
struct SimulationControl {
    enum Phase: String, CaseIterable, Sendable { case admitting, ready, walking, finishing, reporting, done }
    enum Outcome: String, CaseIterable, Sendable { case running, returned, failed, noInitialStates }
    /// What the trace in hand ends with. A returned run returns the last one.
    enum TraceResult: String, CaseIterable, Sendable {
        case none, maximumDepth, deadEnd, violation, deadlock, temporalViolation
    }

    enum Inspection: String, CaseIterable, Sendable {
        case searching, selected, violation
    }

    enum TemporalVerdict: String, CaseIterable, Sendable {
        case unavailable, violated, keepLooking
    }

    /// The number of walks requested and the most steps one walk may take.
    let traceCount: Int
    let maximumDepth: Int

    private(set) var phase: Phase = .admitting
    private(set) var outcome: Outcome = .running
    private(set) var result: TraceResult = .none
    /// At least one initial state passed its checks and the state constraint.
    private(set) var eligible: Bool = false
    /// Walks that have ended with a result.
    private(set) var tracesDone: Int = 0
    /// Steps taken in the current walk.
    private(set) var depth: Int = 0
    private(set) var inspection: Inspection = .searching
    private(set) var rawSuccessorSeen: Bool = false
    /// Independent evidence that at least one observation since the previous completed step contained a raw successor.
    private(set) var observedRawSinceLastStep: Bool = false

    /// A draw is an external input, as is the permutation of actions supplied by the sampling driver.
    /// A selected rank must name a candidate in that order. -1 denotes no such candidate.
    static func sampleIndex(count: Int, rank: Int) -> Int {
        rank >= 0 && rank < count ? rank : -1
    }

    /// The current action's first raw violation wins even if a successor was already admitted.
    static func inspect(violation: Bool, eligible: Bool) -> Inspection {
        violation ? .violation : (eligible ? .selected : .searching)
    }

    /// A trace with no selected action has either stopped or exhausted permitted successors.
    static func exhausted(checkDeadlock: Bool, stopped: Bool) -> TraceResult {
        checkDeadlock && stopped ? .deadlock : .deadEnd
    }

    @Assumption var positiveTraceCount: Bool { traceCount > 0 }
    @Assumption var positiveMaximumDepth: Bool { maximumDepth > 0 }

    @Action mutating func admitInitial() throws {
        try #when(phase == .admitting)
        eligible = true
    }

    @Action mutating func initialViolation() throws {
        try #when(phase == .admitting)
        phase = .reporting
        result = .violation
    }

    @Action mutating func initialFailure() throws {
        try #when(phase == .admitting)
        phase = .done
        outcome = .failed
    }

    @Action mutating func finishAdmission() throws {
        try #when(phase == .admitting && eligible)
        phase = .ready
    }

    @Action mutating func noInitialStates() throws {
        try #when(phase == .admitting && !eligible)
        phase = .done
        outcome = .noInitialStates
    }

    @Action mutating func startTrace() throws {
        try #when(phase == .ready)
        phase = .walking
        result = .none
        depth = 0
        inspection = .searching
        rawSuccessorSeen = false
        observedRawSinceLastStep = false
    }

    /// Continue running precisely while the last trace was inconclusive and a requested trace remains.
    static func canContinue(result: TraceResult, tracesDone: Int, traceCount: Int) -> Bool {
        tracesDone < traceCount && (result == .maximumDepth || result == .deadEnd)
    }

    static func hasDepthRemaining(depth: Int, limit: Int) -> Bool { depth < limit }

    static func analyzeTemporal(hasClaims: Bool, specification: Bool) -> Bool { hasClaims && specification }

    static func hasFairnessEvidence(needsFairness: Bool, available: Bool) -> Bool { !needsFairness || available }

    static func temporalVerdict(available: Bool, violated: Bool) -> TemporalVerdict {
        !available ? .unavailable : (violated ? .violated : .keepLooking)
    }

    static func consistentEnabledness(observed: Bool, previous: Bool, current: Bool) -> Bool {
        !observed || previous == current
    }

    /// The caller scans the shuffled actions in order. It may inspect another action only if the previous one
    /// had neither an invariant violation nor an eligible successor.
    @Action mutating func inspectAction(raw: Bool, violation: Bool, hasEligible: Bool) throws {
        try #when(phase == .walking && Self.hasDepthRemaining(depth: depth, limit: maximumDepth)
            && inspection != .selected && inspection != .violation)
        try #when(raw || (!violation && !hasEligible))
        inspection = Self.inspect(violation: violation, eligible: hasEligible)
        rawSuccessorSeen = rawSuccessorSeen || raw
        if raw { observedRawSinceLastStep = true }
    }

    @Action mutating func step() throws {
        try #when(phase == .walking && Self.hasDepthRemaining(depth: depth, limit: maximumDepth) && inspection == .selected)
        depth += 1
        inspection = .searching
        rawSuccessorSeen = false
        observedRawSinceLastStep = false
    }

    @Action mutating func successorViolation() throws {
        try #when(phase == .walking && Self.hasDepthRemaining(depth: depth, limit: maximumDepth) && inspection == .violation)
        phase = .reporting
        result = .violation
        tracesDone += 1
    }

    @Action mutating func deadlock() throws {
        try #when(phase == .walking && Self.hasDepthRemaining(depth: depth, limit: maximumDepth) && !rawSuccessorSeen)
        phase = .reporting
        result = .deadlock
        tracesDone += 1
    }

    @Action mutating func deadEnd() throws {
        try #when(phase == .walking && Self.hasDepthRemaining(depth: depth, limit: maximumDepth)
            && inspection != .selected && inspection != .violation)
        phase = .finishing
        result = .deadEnd
    }

    @Action mutating func reachMaximumDepth() throws {
        try #when(phase == .walking && depth == maximumDepth)
        phase = .finishing
        result = .maximumDepth
    }

    @Action mutating func walkFailure() throws {
        try #when(phase == .walking && Self.hasDepthRemaining(depth: depth, limit: maximumDepth))
        phase = .done
        outcome = .failed
    }

    @Action mutating func finishInconclusive() throws {
        try #when(phase == .finishing)
        phase = .reporting
        tracesDone += 1
    }

    @Action mutating func temporalViolation() throws {
        try #when(phase == .finishing)
        phase = .reporting
        result = .temporalViolation
        tracesDone += 1
    }

    @Action mutating func finishFailure() throws {
        try #when(phase == .finishing)
        phase = .done
        outcome = .failed
    }

    @Action mutating func reportFailure() throws {
        try #when(phase == .reporting)
        phase = .done
        outcome = .failed
    }

    @Action mutating func continueRun() throws {
        try #when(phase == .reporting && Self.canContinue(result: result, tracesDone: tracesDone, traceCount: traceCount))
        phase = .ready
    }

    @Action mutating func returnResult() throws {
        try #when(phase == .reporting && !Self.canContinue(result: result, tracesDone: tracesDone, traceCount: traceCount))
        phase = .done
        outcome = .returned
    }

    @Invariant var bounded: Bool {
        tracesDone >= 0 && tracesDone <= traceCount && depth >= 0 && depth <= maximumDepth
    }

    @Invariant var doneHasOutcome: Bool {
        (phase == .done) == (outcome != .running)
    }

    @Invariant var returnedHasResult: Bool {
        outcome != .returned || result != .none
    }

    @Invariant var inconclusiveReturnCompletedEveryTrace: Bool {
        outcome != .returned || (result != .maximumDepth && result != .deadEnd)
            || tracesDone == traceCount
    }

    @Invariant var returnWithoutWalkIsInitialViolation: Bool {
        outcome != .returned || tracesDone > 0 || result == .violation
    }

    @Invariant var walkHasBudget: Bool {
        (phase != .ready && phase != .walking && phase != .finishing)
            || (eligible && tracesDone < traceCount)
    }

    @Invariant var walkingHasNoResult: Bool {
        phase != .walking || result == .none
    }

    @Invariant var maximumDepthResultIsAtTheLimit: Bool {
        result != .maximumDepth || depth == maximumDepth
    }

    @Invariant var noInitialStatesMeansNoneEligible: Bool {
        outcome != .noInitialStates || (!eligible && tracesDone == 0)
    }

    @Invariant var nextWalkFollowsOnlyAnInconclusiveOne: Bool {
        phase != .ready || result == .none || result == .maximumDepth || result == .deadEnd
    }

    @Invariant var finishingHasStopReason: Bool {
        phase != .finishing || result == .maximumDepth || result == .deadEnd
    }

    @Invariant var stopBeforeTheLimitIsBelowTheLimit: Bool {
        (result != .deadEnd && result != .deadlock && result != .violation)
            || depth < maximumDepth
    }

    @Invariant var reportFollowsAWalkOrAnInitialViolation: Bool {
        phase != .reporting || tracesDone > 0 || (result == .violation && depth == 0)
    }

    @Invariant var rawObservationPersistsUntilStep: Bool {
        rawSuccessorSeen == observedRawSinceLastStep
    }

    @Invariant var admissionPrecedesAllWalks: Bool {
        phase != .admitting || (depth == 0 && tracesDone == 0 && result == .none
            && inspection == .searching && !rawSuccessorSeen)
    }

    @Invariant var decidingInspectionHasPriority: Bool {
        Self.inspect(violation: true, eligible: true) == .violation
            && Self.inspect(violation: true, eligible: false) == .violation
            && Self.inspect(violation: false, eligible: true) == .selected
            && Self.inspect(violation: false, eligible: false) == .searching
    }

    @Invariant var stopAndEnablednessUseObservedEvidence: Bool {
        [false, true].allSatisfy { check in
            [false, true].allSatisfy { stopped in
                Self.exhausted(checkDeadlock: check, stopped: stopped) == (check && stopped ? .deadlock : .deadEnd)
                    && [false, true].allSatisfy { current in
                        Self.consistentEnabledness(observed: check, previous: stopped, current: current)
                            == (!check || stopped == current)
                    }
            }
        }
    }

    @Invariant var selectedActionHasRawSuccessor: Bool {
        inspection == .searching || rawSuccessorSeen
    }

    @Invariant var successorFindingCameFromInspection: Bool {
        result != .violation || tracesDone == 0 || inspection == .violation
    }

    @Invariant var deadlockHasNoRawSuccessor: Bool {
        result != .deadlock || !rawSuccessorSeen
    }

    @Invariant var sampledRanksNameOfferedValues: Bool {
        Self.sampleIndex(count: 0, rank: 0) == -1 && (0..<maximumDepth).allSatisfy { offset in
            let count = offset + 1
            return Self.sampleIndex(count: count, rank: -1) == -1
                && Self.sampleIndex(count: count, rank: count) == -1
                && (0..<count).allSatisfy { rank in Self.sampleIndex(count: count, rank: rank) == rank }
        }
    }

    @Invariant var reportContinuationIsInconclusive: Bool {
        Self.canContinue(result: result, tracesDone: tracesDone, traceCount: traceCount)
            == ((result == .maximumDepth || result == .deadEnd) && tracesDone < traceCount)
    }

    @Invariant var temporalCheckRequiresEvidence: Bool {
        Self.analyzeTemporal(hasClaims: true, specification: true)
            && !Self.analyzeTemporal(hasClaims: false, specification: true)
            && !Self.analyzeTemporal(hasClaims: true, specification: false)
            && Self.hasFairnessEvidence(needsFairness: false, available: false)
            && Self.hasFairnessEvidence(needsFairness: true, available: true)
            && !Self.hasFairnessEvidence(needsFairness: true, available: false)
            && Self.temporalVerdict(available: false, violated: true) == .unavailable
            && Self.temporalVerdict(available: true, violated: true) == .violated
            && Self.temporalVerdict(available: true, violated: false) == .keepLooking
    }

    // Every run ends: each action moves the run forward within its budget, and until the run is done some action
    // that changes the state is enabled.
    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
