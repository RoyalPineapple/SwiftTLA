import SwiftTLA
import SwiftTLAMacros

/// The control state of breadth-first exploration: admission of initial states, layers,
/// expansion of one source at a time, the state budget, and the terminal outcomes.
///
/// The model owns order and termination only. Which successor is new, which check fails and
/// what a snapshot hashes to are answers the driver supplies by choosing the action.
@TLAModel
enum ExplorationControl {
    enum Phase: String, CaseIterable, Sendable { case admitting, expanding, done }
    enum Outcome: String, CaseIterable, Sendable {
        case running, exhausted, violation, reachability, evaluationFailure, stateLimit, noInitialStates
    }

    struct State {
        var phase: Phase = .admitting
        var outcome: Outcome = .running
        /// States inserted so far. Each has an id below this count.
        var discovered: Int = 0
        /// The next state to expand.
        var head: Int = 0
        /// One past the last state of the current layer.
        var layerEnd: Int = 0
        /// Layers started. Initial states are at level one.
        var level: Int = 0
        /// A source has been taken and its successors are being visited.
        var visiting: Bool = false
        /// An evaluation failure was recorded and the run went on. It decides how an exhausted run ends.
        var failureRecorded: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case admitInitial, initialOverBudget, initialViolation, initialReachability, initialEvaluationFailure
        case finishAdmission, noInitialStates
        case startLayer, takeSource, discoverSuccessor, successorOverBudget
        case successorViolation, successorReachability, successorEvaluationFailure
        case recordEvaluationFailure, finishSource, exhaust, exhaustAfterFailure
    }

    /// The most states a run may insert. A check instance binds a small value; the driver binds its own.
    struct Configuration: Sendable {
        let budget: Int
    }

    static let spec: TLASpec = #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
        Assume(config.budget > 0)

        Do(Action.admitInitial, when: state.phase == .admitting && state.discovered < config.budget) {
            state.discovered += 1
        }
        Do(Action.initialOverBudget, when: state.phase == .admitting && state.discovered == config.budget) {
            state.phase.set(.done)
            state.outcome.set(.stateLimit)
        }
        Do(Action.initialViolation, when: state.phase == .admitting) {
            state.phase.set(.done)
            state.outcome.set(.violation)
        }
        Do(Action.initialReachability, when: state.phase == .admitting) {
            state.phase.set(.done)
            state.outcome.set(.reachability)
        }
        Do(Action.initialEvaluationFailure, when: state.phase == .admitting) {
            state.phase.set(.done)
            state.outcome.set(.evaluationFailure)
        }
        Do(Action.finishAdmission, when: state.phase == .admitting && state.discovered > 0) {
            state.phase.set(.expanding)
        }
        Do(Action.noInitialStates, when: state.phase == .admitting && state.discovered == 0) {
            state.phase.set(.done)
            state.outcome.set(.noInitialStates)
        }

        Do(Action.startLayer, when: state.phase == .expanding && !state.visiting
            && state.head == state.layerEnd && state.head < state.discovered) {
            state.level += 1
            state.layerEnd.set(state.discovered)
        }
        Do(Action.takeSource, when: state.phase == .expanding && !state.visiting && state.head < state.layerEnd) {
            state.head += 1
            state.visiting.set(true)
        }
        Do(Action.discoverSuccessor, when: state.phase == .expanding && state.visiting && state.discovered < config.budget) {
            state.discovered += 1
        }
        Do(Action.successorOverBudget, when: state.phase == .expanding && state.visiting && state.discovered == config.budget) {
            state.phase.set(.done)
            state.outcome.set(.stateLimit)
            state.visiting.set(false)
        }
        Do(Action.successorViolation, when: state.phase == .expanding && state.visiting) {
            state.phase.set(.done)
            state.outcome.set(.violation)
            state.visiting.set(false)
        }
        Do(Action.successorReachability, when: state.phase == .expanding && state.visiting) {
            state.phase.set(.done)
            state.outcome.set(.reachability)
            state.visiting.set(false)
        }
        Do(Action.successorEvaluationFailure, when: state.phase == .expanding && state.visiting) {
            state.phase.set(.done)
            state.outcome.set(.evaluationFailure)
            state.visiting.set(false)
        }
        Do(Action.recordEvaluationFailure, when: state.phase != .done && !state.failureRecorded) {
            state.failureRecorded.set(true)
        }
        Do(Action.finishSource, when: state.phase == .expanding && state.visiting) {
            state.visiting.set(false)
        }
        Do(Action.exhaust, when: state.phase == .expanding && !state.visiting && state.head == state.discovered
            && !state.failureRecorded) {
            state.phase.set(.done)
            state.outcome.set(.exhausted)
        }
        Do(Action.exhaustAfterFailure, when: state.phase == .expanding && !state.visiting
            && state.head == state.discovered && state.failureRecorded) {
            state.phase.set(.done)
            state.outcome.set(.evaluationFailure)
        }

        Invariant("ordered") {
            state.head <= state.layerEnd
            state.layerEnd <= state.discovered
            state.discovered <= config.budget
        }
        Invariant("doneHasOutcome") {
            (state.phase == .done) == (state.outcome != .running)
        }
        Invariant("everyLayerIsNonempty") {
            state.level <= state.discovered
        }
        Invariant("exhaustedMeansNothingPending") {
            state.outcome != .exhausted || state.head == state.discovered
        }
        Invariant("exhaustedMeansNoRecordedFailure") {
            state.outcome != .exhausted || !state.failureRecorded
        }
        Invariant("visitingOnlyWhileExpanding") {
            !state.visiting || state.phase == .expanding
        }
    }
}
