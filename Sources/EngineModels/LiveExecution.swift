import SwiftTLA
import SwiftTLAMacros

/// Makes the admission and failure decisions for one run of a live SwiftTLA machine.
///
/// ## Why this matters
///
/// A live machine accepts an external input, runs an authored action, and can then run internal process or wire steps.
/// The system scheduler chooses their order. `LiveExecution` governs whether the machine can accept the input and what an interrupted run means.
///
/// Consider an error before any step commits. The machine retains its previous state and can accept another input.
/// After a step commits, an error can leave the actor partway through its run. The actor must stop instead of pretending that the earlier run was fully rolled back.
///
/// ## Decisions and configuration
///
/// `actorAdmission` decides whether an actor can accept the input. A stopped actor refuses it, followed in priority by an input outside its candidate domain.
/// `sessionAdmission` rejects closed sessions and sessions that already run an input. An open idle session accepts a new input.
/// `stepAdmission` checks cancellation before the step limit. `cancellationDue` identifies the positions at which the host checks for cancellation.
/// The host supplies the interval and the cancellation result because the model has no access to the task scheduler or clock.
///
/// The model configuration supplies a positive `stepLimit`. `phase` is `.idle`, `.running` or `.stopped`.
/// `inputCommitted` records the optional input and `committed` counts only internal turns against the limit.
/// A roster may be prepared once between commits. Only a committed input or turn can change the live sites.
/// `failure` identifies an interrupted actor or session, and `everStopped` records the permanent stop of the actor.
///
/// `begin` starts a run for an idle admitted actor. `commitInput` records an accepted input before its outputs leave.
/// `commit` advances the internal turn count within the limit. A startup run has no input.
/// `finish` returns a completed run to idle. `fail` also returns to idle when no step committed.
/// A failed actor stops permanently after a commit. A deferred drain failure or an invalid service reply stops
/// the actor even before a commit. A session can send again from its last committed state.
///
/// `MachineActor.swift` and `LiveMachine.swift` use the generated admission and stop helpers. `RunToCompletion.swift` uses the step-budget and cancellation decisions.
/// These callers apply authored transitions and effects. The model itself observes whether a step can run and whether it succeeded.
///
/// ## What the invariants check
///
/// The claims check bounded commitment, recovery before any commit, and permanent stopping after a committed failure.
/// The admission claims cover the stopped, closed, reentrant and out-of-domain cases independently of the actual actor or session.
/// The cancellation claim gives an observed cancellation priority over a step-limit failure.
/// The model supports many successful runs, so it has no global termination requirement. Under `@Fair`, `admittedRunEventuallyEnds` requires each admitted run to finish or stop.
@Fair
@TLAModel
package struct LiveExecution {
    package enum ActorAdmission: String, CaseIterable, Sendable {
        case admit, stopped, outOfDomain
    }
    package enum SessionAdmission: String, CaseIterable, Sendable {
        case admit, closed, reentrant
    }
    package enum StepAdmission: String, CaseIterable, Sendable {
        case admit, cancelled, limit
    }
    package enum Phase: String, CaseIterable, Sendable {
        case idle, running, stopped
    }

    package enum Failure: String, CaseIterable, Sendable {
        case none, actor, session, drain, invalidReply
    }

    /// One offered input is taken or refused before any internal turn.
    enum Demand: String, CaseIterable, Sendable {
        case offer, settle, finished, refused
    }

    static func following(_ demand: Demand, moved: Bool) -> Demand {
        let sent = moved ? Demand.settle : Demand.refused
        let settled = moved ? Demand.settle : Demand.finished
        return demand == Demand.offer ? sent : (demand == Demand.settle ? settled : demand)
    }

    let stepLimit: Int
    @Owned private(set) var scheduler = Scheduler()
    private(set) var phase: Phase = .idle
    private(set) var prepared = false
    private(set) var inputCommitted: Bool = false
    private(set) var committed: Int = 0
    private(set) var failure: Failure = .none
    private(set) var everStopped: Bool = false

    init(stepLimit: Int) { self.stepLimit = stepLimit }

    @Assumption var validLimit: Bool { stepLimit > 0 }

    static func actorAdmission(stopped: Bool, inDomain: Bool) -> ActorAdmission {
        stopped ? ActorAdmission.stopped : (inDomain ? ActorAdmission.admit : ActorAdmission.outOfDomain)
    }

    static func sessionAdmission(connected: Bool, running: Bool) -> SessionAdmission {
        !connected ? SessionAdmission.closed : (running ? SessionAdmission.reentrant : SessionAdmission.admit)
    }

    static func cancellationDue(steps: Int, interval: Int) -> Bool { steps % interval == 0 }

    static func stepAdmission(steps: Int, limit: Int, cancelled: Bool) -> StepAdmission {
        cancelled ? StepAdmission.cancelled : (steps < limit ? StepAdmission.admit : StepAdmission.limit)
    }

    @Action mutating func begin(@In([false, true]) inDomain: Bool) throws {
        try #when(phase != .running && Self.actorAdmission(stopped: phase == .stopped, inDomain: inDomain) == ActorAdmission.admit)
        phase = .running
        inputCommitted = false
        committed = 0
        failure = .none
    }

    @Action mutating func commitInput() throws {
        try #when(phase == .running && !inputCommitted && committed == 0)
        inputCommitted = true
        prepared = false
    }

    /// Fixed rosters are prepared once. A changed roster supplies the old
    /// order translated into the current positions, with zero for departures.
    @Action mutating func prepare(@In([2]) count: Int, @In([[1, 2], [2, 1]]) previous: [Int]) throws {
        try #when(phase == .running && !prepared && count >= 0)
        let present = (1..<count + 1).map { position in position }
        scheduler.reconcile(present, in: previous)
        prepared = true
    }

    @Action mutating func commit(@In([1, 2]) position: Int) throws {
        try #when(phase == .running && committed < stepLimit && scheduler.order.contains(position))
        scheduler.record(position)
        committed += 1
        prepared = false
    }

    @Action mutating func finish() throws {
        try #when(phase == .running)
        phase = .idle
        prepared = false
    }

    var hasCommitted: Bool { inputCommitted || committed > 0 }

    @Action mutating func fail(@In([Failure.actor, Failure.session, Failure.drain, Failure.invalidReply]) cause: Failure) throws {
        try #when(phase == .running && cause != .none)
        failure = cause
        prepared = false
        // The history records an irreversible failure independently of the phase transition.
        everStopped = everStopped || cause == .drain || cause == .invalidReply || (cause == .actor && (inputCommitted || committed > 0))
        let terminal = cause == .drain || cause == .invalidReply || (cause == .actor && hasCommitted)
        phase = terminal ? Phase.stopped : Phase.idle
    }

    @Invariant var inputIsOfferedOnce: Bool {
        Self.following(.offer, moved: true) == Demand.settle
            && Self.following(.offer, moved: false) == Demand.refused
            && Self.following(.settle, moved: true) == Demand.settle
            && Self.following(.settle, moved: false) == Demand.finished
            && Self.following(.refused, moved: true) == Demand.refused
            && Self.following(.finished, moved: true) == Demand.finished
    }
    @Invariant var uniquePositions: Bool {
        let order = scheduler.order
        return Set(order).count == order.count && order.allSatisfy { position in position > 0 && position <= order.count }
    }
    @Invariant var commitWithinBudget: Bool { committed >= 0 && committed <= stepLimit }
    @Invariant var failureBeforeCommitIsRecoverable: Bool { failure != .actor || inputCommitted || committed > 0 || phase == .idle }
    @Invariant var committedFailureStops: Bool { failure != .actor || (!inputCommitted && committed == 0) || phase == .stopped }
    @Invariant var asynchronousFailureStops: Bool {
        (failure != .drain && failure != .invalidReply) || phase == .stopped
    }
    @Invariant var sessionCanResume: Bool { failure != .session || phase == .idle }
    @Invariant var stoppingIsPermanent: Bool {
        everStopped == (phase == .stopped)
            && (!everStopped || failure == .drain || failure == .invalidReply || (failure == .actor && (inputCommitted || committed > 0)))
    }
    @Invariant var rejectsStoppedOrOutOfDomainInputs: Bool {
        [false, true].allSatisfy { stopped in
            [false, true].allSatisfy { inDomain in
                let answer = Self.actorAdmission(stopped: stopped, inDomain: inDomain)
                return (answer == ActorAdmission.stopped) == stopped
                    && (answer == ActorAdmission.outOfDomain) == (!stopped && !inDomain)
                    && (answer == ActorAdmission.admit) == (!stopped && inDomain)
            }
        }
    }
    @Invariant var rejectsClosedOrReentrantSessions: Bool {
        [false, true].allSatisfy { connected in
            [false, true].allSatisfy { running in
                let answer = Self.sessionAdmission(connected: connected, running: running)
                return (answer == SessionAdmission.closed) == !connected
                    && (answer == SessionAdmission.reentrant) == (connected && running)
                    && (answer == SessionAdmission.admit) == (connected && !running)
            }
        }
    }
    @Invariant var cancellationPrecedesBudget: Bool {
        Self.stepAdmission(steps: committed, limit: stepLimit, cancelled: true) == StepAdmission.cancelled
            && (Self.stepAdmission(steps: committed, limit: stepLimit, cancelled: false) == StepAdmission.admit) == (committed < stepLimit)
    }
    @Temporal var admittedRunEventuallyEnds: TemporalProperty { .leadsTo(phase == .running, phase != .running) }
}
