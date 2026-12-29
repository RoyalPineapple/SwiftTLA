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
/// `committed` counts steps that completed in the current run. `failed` records a failure, and `everStopped` records the permanent stop of the actor.
///
/// `begin` starts a run for an idle admitted actor and clears its per-run counters. `commit` advances the counter within the limit.
/// `finish` returns a completed run to idle. `fail` also returns to idle when no step committed.
/// After a committed failure, `fail` sets the terminal stopped phase.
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

    /// One external input can wait for prior work. Once accepted it can never
    /// be offered again, even if a later internal step refuses.
    enum Demand: String, CaseIterable, Sendable {
        case offer, firstTurn, drain, retry, settle, finished, refused
    }
    enum Response: String, CaseIterable, Sendable {
        case moved, quiet, waiting
    }

    static func following(_ demand: Demand, _ response: Response) -> Demand {
        let moved = response == Response.moved
        let sent = moved ? Demand.settle : Demand.refused
        let offer = response == Response.waiting ? Demand.firstTurn : sent
        let first = moved ? Demand.drain : Demand.refused
        let drain = moved ? Demand.drain : Demand.retry
        let settle = moved ? Demand.settle : Demand.finished
        let afterInput = demand == Demand.settle ? settle : demand
        let beforeInput = demand == Demand.firstTurn ? first : (demand == Demand.drain ? drain : sent)
        return demand == Demand.offer ? offer
            : (demand == Demand.firstTurn || demand == Demand.drain || demand == Demand.retry ? beforeInput : afterInput)
    }

    let stepLimit: Int
    private(set) var phase: Phase = .idle
    private(set) var committed: Int = 0
    private(set) var failed: Bool = false
    private(set) var everStopped: Bool = false

    @Assumption var validLimit: Bool { stepLimit > 0 }

    static func actorAdmission(stopped: Bool, inDomain: Bool) -> ActorAdmission {
        stopped ? ActorAdmission.stopped : (inDomain ? ActorAdmission.admit : ActorAdmission.outOfDomain)
    }

    static func sessionAdmission(connected: Bool, running: Bool) -> SessionAdmission {
        !connected ? SessionAdmission.closed : (running ? SessionAdmission.reentrant : SessionAdmission.admit)
    }

    static func stopsAfterFailure(committed: Int) -> Bool { committed > 0 }

    static func cancellationDue(steps: Int, interval: Int) -> Bool { steps % interval == 0 }

    static func stepAdmission(steps: Int, limit: Int, cancelled: Bool) -> StepAdmission {
        cancelled ? StepAdmission.cancelled : (steps < limit ? StepAdmission.admit : StepAdmission.limit)
    }

    @Action mutating func begin(@In([false, true]) inDomain: Bool) throws {
        try #when(phase != .running && Self.actorAdmission(stopped: phase == .stopped, inDomain: inDomain) == ActorAdmission.admit)
        phase = .running
        committed = 0
        failed = false
    }

    @Action mutating func commit() throws {
        try #when(phase == .running && committed < stepLimit)
        committed += 1
    }

    @Action mutating func finish() throws {
        try #when(phase == .running)
        phase = .idle
    }

    @Action mutating func fail() throws {
        try #when(phase == .running)
        failed = true
        // The history records an irreversible failure independently of the phase transition.
        everStopped = everStopped || committed > 0
        phase = Self.stopsAfterFailure(committed: committed) ? Phase.stopped : Phase.idle
    }

    @Invariant var inputWaitsOnlyForProgress: Bool {
        Self.following(.offer, .waiting) == Demand.firstTurn
            && Self.following(.firstTurn, .quiet) == Demand.refused
            && Self.following(.firstTurn, .moved) == Demand.drain
            && Self.following(.drain, .moved) == Demand.drain
            && Self.following(.drain, .quiet) == Demand.retry
            && Self.following(.retry, .waiting) == Demand.refused
            && Self.following(.retry, .moved) == Demand.settle
            && Self.following(.offer, .moved) == Demand.settle
            && Self.following(.offer, .quiet) == Demand.refused
            && Self.following(.settle, .moved) == Demand.settle
            && Self.following(.settle, .quiet) == Demand.finished
    }
    @Invariant var commitWithinBudget: Bool { committed >= 0 && committed <= stepLimit }
    @Invariant var failureBeforeCommitIsRecoverable: Bool { !failed || committed > 0 || phase == .idle }
    @Invariant var committedFailureStops: Bool { !failed || committed == 0 || phase == .stopped }
    @Invariant var stoppingIsPermanent: Bool {
        everStopped == (phase == .stopped) && (!everStopped || (failed && committed > 0))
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
