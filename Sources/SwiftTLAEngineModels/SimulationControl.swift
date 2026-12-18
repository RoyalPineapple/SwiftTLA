import SwiftTLA
import SwiftTLAMacros

/// The control state of a simulation run: admission of initial states, a bounded number of
/// random walks of bounded depth, the temporal check that ends an inconclusive walk, the report
/// of each walk's result, and the terminal outcomes.
///
/// The model owns order and termination only. Which successor was picked, whether a check failed
/// and whether an evaluation threw are answers the driver supplies by choosing the action.
/// The two argument checks (trace count and depth limit) are the model's assumptions; a run that
/// fails them never starts. Every later `throw` is one of the failure actions.
///
/// A walk counts as done when it has a result, before that result is reported. `depth` counts
/// completed steps, so a failure while a step is being taken is sent before the step.
@TLAModel
struct SimulationControl {
    enum Phase: String, CaseIterable, Sendable { case admitting, ready, walking, finishing, reporting, done }
    enum Outcome: String, CaseIterable, Sendable { case running, returned, failed, noInitialStates }
    /// What the trace in hand ends with. A returned run returns the last one.
    enum TraceResult: String, CaseIterable, Sendable {
        case none, maximumDepth, deadEnd, violation, deadlock, temporalViolation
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

    @Assumption var positiveTraceCount: Bool { traceCount > 0 }
    @Assumption var positiveMaximumDepth: Bool { maximumDepth > 0 }

    @Action("admitInitial") mutating func admitInitial() throws {
        try require(phase == .admitting)
        eligible = true
    }

    @Action("initialViolation") mutating func initialViolation() throws {
        try require(phase == .admitting)
        phase = .reporting
        result = .violation
    }

    @Action("initialFailure") mutating func initialFailure() throws {
        try require(phase == .admitting)
        phase = .done
        outcome = .failed
    }

    @Action("finishAdmission") mutating func finishAdmission() throws {
        try require(phase == .admitting && eligible)
        phase = .ready
    }

    @Action("noInitialStates") mutating func noInitialStates() throws {
        try require(phase == .admitting && !eligible)
        phase = .done
        outcome = .noInitialStates
    }

    @Action("startTrace") mutating func startTrace() throws {
        try require(phase == .ready)
        phase = .walking
        result = .none
        depth = 0
    }

    @Action("step") mutating func step() throws {
        try require(phase == .walking && depth < maximumDepth)
        depth += 1
    }

    @Action("successorViolation") mutating func successorViolation() throws {
        try require(phase == .walking && depth < maximumDepth)
        phase = .reporting
        result = .violation
        tracesDone += 1
    }

    @Action("deadlock") mutating func deadlock() throws {
        try require(phase == .walking && depth < maximumDepth)
        phase = .reporting
        result = .deadlock
        tracesDone += 1
    }

    @Action("deadEnd") mutating func deadEnd() throws {
        try require(phase == .walking && depth < maximumDepth)
        phase = .finishing
        result = .deadEnd
    }

    @Action("reachMaximumDepth") mutating func reachMaximumDepth() throws {
        try require(phase == .walking && depth == maximumDepth)
        phase = .finishing
        result = .maximumDepth
    }

    @Action("walkFailure") mutating func walkFailure() throws {
        try require(phase == .walking && depth < maximumDepth)
        phase = .done
        outcome = .failed
    }

    @Action("finishInconclusive") mutating func finishInconclusive() throws {
        try require(phase == .finishing)
        phase = .reporting
        tracesDone += 1
    }

    @Action("temporalViolation") mutating func temporalViolation() throws {
        try require(phase == .finishing)
        phase = .reporting
        result = .temporalViolation
        tracesDone += 1
    }

    @Action("finishFailure") mutating func finishFailure() throws {
        try require(phase == .finishing)
        phase = .done
        outcome = .failed
    }

    @Action("reportFailure") mutating func reportFailure() throws {
        try require(phase == .reporting)
        phase = .done
        outcome = .failed
    }

    @Action("continueRun") mutating func continueRun() throws {
        try require(phase == .reporting && tracesDone < traceCount
            && (result == .maximumDepth || result == .deadEnd))
        phase = .ready
    }

    @Action("returnResult") mutating func returnResult() throws {
        try require(phase == .reporting && (tracesDone == traceCount
            || (result != .maximumDepth && result != .deadEnd)))
        phase = .done
        outcome = .returned
    }

    @Invariant("bounded") var bounded: Bool {
        tracesDone <= traceCount && depth <= maximumDepth
    }

    @Invariant("doneHasOutcome") var doneHasOutcome: Bool {
        (phase == .done) == (outcome != .running)
    }

    @Invariant("returnedHasResult") var returnedHasResult: Bool {
        outcome != .returned || result != .none
    }

    @Invariant("inconclusiveReturnCompletedEveryTrace") var inconclusiveReturnCompletedEveryTrace: Bool {
        outcome != .returned || (result != .maximumDepth && result != .deadEnd)
            || tracesDone == traceCount
    }

    @Invariant("returnWithoutWalkIsInitialViolation") var returnWithoutWalkIsInitialViolation: Bool {
        outcome != .returned || tracesDone > 0 || result == .violation
    }

    @Invariant("walkHasBudget") var walkHasBudget: Bool {
        (phase != .ready && phase != .walking && phase != .finishing)
            || (eligible && tracesDone < traceCount)
    }

    @Invariant("walkingHasNoResult") var walkingHasNoResult: Bool {
        phase != .walking || result == .none
    }

    @Invariant("maximumDepthResultIsAtTheLimit") var maximumDepthResultIsAtTheLimit: Bool {
        result != .maximumDepth || depth == maximumDepth
    }

    @Invariant("noInitialStatesMeansNoneEligible") var noInitialStatesMeansNoneEligible: Bool {
        outcome != .noInitialStates || (!eligible && tracesDone == 0)
    }

    @Invariant("nextWalkFollowsOnlyAnInconclusiveOne") var nextWalkFollowsOnlyAnInconclusiveOne: Bool {
        phase != .ready || result == .none || result == .maximumDepth || result == .deadEnd
    }

    @Invariant("finishingHasStopReason") var finishingHasStopReason: Bool {
        phase != .finishing || result == .maximumDepth || result == .deadEnd
    }

    @Invariant("stopBeforeTheLimitIsBelowTheLimit") var stopBeforeTheLimitIsBelowTheLimit: Bool {
        (result != .deadEnd && result != .deadlock && result != .violation)
            || depth < maximumDepth
    }

    @Invariant("reportFollowsAWalkOrAnInitialViolation") var reportFollowsAWalkOrAnInitialViolation: Bool {
        phase != .reporting || tracesDone > 0 || (result == .violation && depth == 0)
    }
}
