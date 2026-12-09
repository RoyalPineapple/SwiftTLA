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
enum SimulationControl {
    enum Phase: String, CaseIterable, Sendable { case admitting, ready, walking, finishing, reporting, done }
    enum Outcome: String, CaseIterable, Sendable { case running, returned, failed, noInitialStates }
    /// What the trace in hand ends with. A returned run returns the last one.
    enum TraceResult: String, CaseIterable, Sendable {
        case none, maximumDepth, deadEnd, violation, deadlock, temporalViolation
    }

    struct State {
        var phase: Phase = .admitting
        var outcome: Outcome = .running
        var result: TraceResult = .none
        /// At least one initial state passed its checks and the state constraint.
        var eligible: Bool = false
        /// Walks that have ended with a result.
        var tracesDone: Int = 0
        /// Steps taken in the current walk.
        var depth: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case admitInitial, initialViolation, initialFailure, finishAdmission, noInitialStates
        case startTrace, step, successorViolation, deadlock, deadEnd, reachMaximumDepth, walkFailure
        case finishInconclusive, temporalViolation, finishFailure
        case reportFailure, continueRun, returnResult
    }

    /// The number of walks requested and the most steps one walk may take.
    struct Configuration: Sendable {
        let traceCount: Int
        let maximumDepth: Int
    }

    static let spec: TLASpec = #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
        Assume(config.traceCount > 0)
        Assume(config.maximumDepth > 0)

        Do(Action.admitInitial, when: state.phase == .admitting) {
            state.eligible.set(true)
        }
        Do(Action.initialViolation, when: state.phase == .admitting) {
            state.phase.set(.reporting)
            state.result.set(.violation)
        }
        Do(Action.initialFailure, when: state.phase == .admitting) {
            state.phase.set(.done)
            state.outcome.set(.failed)
        }
        Do(Action.finishAdmission, when: state.phase == .admitting && state.eligible) {
            state.phase.set(.ready)
        }
        Do(Action.noInitialStates, when: state.phase == .admitting && !state.eligible) {
            state.phase.set(.done)
            state.outcome.set(.noInitialStates)
        }

        Do(Action.startTrace, when: state.phase == .ready) {
            state.phase.set(.walking)
            state.result.set(.none)
            state.depth.set(0)
        }
        Do(Action.step, when: state.phase == .walking && state.depth < config.maximumDepth) {
            state.depth += 1
        }
        Do(Action.successorViolation, when: state.phase == .walking && state.depth < config.maximumDepth) {
            state.phase.set(.reporting)
            state.result.set(.violation)
            state.tracesDone += 1
        }
        Do(Action.deadlock, when: state.phase == .walking && state.depth < config.maximumDepth) {
            state.phase.set(.reporting)
            state.result.set(.deadlock)
            state.tracesDone += 1
        }
        Do(Action.deadEnd, when: state.phase == .walking && state.depth < config.maximumDepth) {
            state.phase.set(.finishing)
            state.result.set(.deadEnd)
        }
        Do(Action.reachMaximumDepth, when: state.phase == .walking && state.depth == config.maximumDepth) {
            state.phase.set(.finishing)
            state.result.set(.maximumDepth)
        }
        Do(Action.walkFailure, when: state.phase == .walking && state.depth < config.maximumDepth) {
            state.phase.set(.done)
            state.outcome.set(.failed)
        }

        Do(Action.finishInconclusive, when: state.phase == .finishing) {
            state.phase.set(.reporting)
            state.tracesDone += 1
        }
        Do(Action.temporalViolation, when: state.phase == .finishing) {
            state.phase.set(.reporting)
            state.result.set(.temporalViolation)
            state.tracesDone += 1
        }
        Do(Action.finishFailure, when: state.phase == .finishing) {
            state.phase.set(.done)
            state.outcome.set(.failed)
        }

        Do(Action.reportFailure, when: state.phase == .reporting) {
            state.phase.set(.done)
            state.outcome.set(.failed)
        }
        Do(Action.continueRun, when: state.phase == .reporting && state.tracesDone < config.traceCount
            && (state.result == .maximumDepth || state.result == .deadEnd)) {
            state.phase.set(.ready)
        }
        Do(Action.returnResult, when: state.phase == .reporting && (state.tracesDone == config.traceCount
            || (state.result != .maximumDepth && state.result != .deadEnd))) {
            state.phase.set(.done)
            state.outcome.set(.returned)
        }

        Invariant("bounded") {
            state.tracesDone <= config.traceCount
            state.depth <= config.maximumDepth
        }
        Invariant("doneHasOutcome") {
            (state.phase == .done) == (state.outcome != .running)
        }
        Invariant("returnedHasResult") {
            state.outcome != .returned || state.result != .none
        }
        Invariant("inconclusiveReturnCompletedEveryTrace") {
            state.outcome != .returned || (state.result != .maximumDepth && state.result != .deadEnd)
                || state.tracesDone == config.traceCount
        }
        Invariant("returnWithoutWalkIsInitialViolation") {
            state.outcome != .returned || state.tracesDone > 0 || state.result == .violation
        }
        Invariant("walkHasBudget") {
            (state.phase != .ready && state.phase != .walking && state.phase != .finishing)
                || (state.eligible && state.tracesDone < config.traceCount)
        }
        Invariant("walkingHasNoResult") {
            state.phase != .walking || state.result == .none
        }
        Invariant("maximumDepthResultIsAtTheLimit") {
            state.result != .maximumDepth || state.depth == config.maximumDepth
        }
        Invariant("noInitialStatesMeansNoneEligible") {
            state.outcome != .noInitialStates || (!state.eligible && state.tracesDone == 0)
        }
        Invariant("nextWalkFollowsOnlyAnInconclusiveOne") {
            state.phase != .ready || state.result == .none || state.result == .maximumDepth || state.result == .deadEnd
        }
        Invariant("finishingHasStopReason") {
            state.phase != .finishing || state.result == .maximumDepth || state.result == .deadEnd
        }
        Invariant("stopBeforeTheLimitIsBelowTheLimit") {
            (state.result != .deadEnd && state.result != .deadlock && state.result != .violation)
                || state.depth < config.maximumDepth
        }
        Invariant("reportFollowsAWalkOrAnInitialViolation") {
            state.phase != .reporting || state.tracesDone > 0 || (state.result == .violation && state.depth == 0)
        }
    }
}
