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
@Fair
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
    }

    @Action mutating func step() throws {
        try #when(phase == .walking && depth < maximumDepth)
        depth += 1
    }

    @Action mutating func successorViolation() throws {
        try #when(phase == .walking && depth < maximumDepth)
        phase = .reporting
        result = .violation
        tracesDone += 1
    }

    @Action mutating func deadlock() throws {
        try #when(phase == .walking && depth < maximumDepth)
        phase = .reporting
        result = .deadlock
        tracesDone += 1
    }

    @Action mutating func deadEnd() throws {
        try #when(phase == .walking && depth < maximumDepth)
        phase = .finishing
        result = .deadEnd
    }

    @Action mutating func reachMaximumDepth() throws {
        try #when(phase == .walking && depth == maximumDepth)
        phase = .finishing
        result = .maximumDepth
    }

    @Action mutating func walkFailure() throws {
        try #when(phase == .walking && depth < maximumDepth)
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
        try #when(phase == .reporting && tracesDone < traceCount
            && (result == .maximumDepth || result == .deadEnd))
        phase = .ready
    }

    @Action mutating func returnResult() throws {
        try #when(phase == .reporting && (tracesDone == traceCount
            || (result != .maximumDepth && result != .deadEnd)))
        phase = .done
        outcome = .returned
    }

    @Invariant var bounded: Bool {
        tracesDone <= traceCount && depth <= maximumDepth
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

    // Every run ends: each action moves the run forward within its budget, and until the run is done some action
    // that changes the state is enabled.
    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
