import SwiftTLA
import SwiftTLAMacros

/// The control state of one effect session (`TransitionEffectSession`): a send takes a step on a
/// copy of the machine, commits it, then delivers the step's requests in issue order, and a
/// receiver may send again while a send is in flight.
///
/// The model owns order only. Whether the step failed, how many requests it issued and whether a
/// receiver sent again are answers the driver supplies by choosing the action. The model does not
/// hold the user's machine, the action or the requests.
///
/// The statements of `TransitionEffectSession`, in order, and the action each one sends:
///
/// | Statement in `TransitionEffects.swift`                         | Action       |
/// |----------------------------------------------------------------|--------------|
/// | `connect`: the closure finds the session released and throws   | `release`, then `refuse` (no session is left to send them) |
/// | `send`: `guard let receiver else { throw CancellationError() }` (never connected, or after `close()`) | `refuse`     |
/// | `send`: entry, receiver present                                | `begin`      |
/// | `var candidate = machine`                                      | (work of `begin`) |
/// | `try perform(&candidate, action)` throws                       | `rejectStep` |
/// | `try perform(&candidate, action)` returns `requests`           | `issue`, once for each request |
/// | `machine = candidate`                                          | `commit`     |
/// | `for request in requests { request(receiver) }`, each turn     | `deliver`, before the call |
/// | the loop ends and `send` returns                               | `finish`     |
///
/// A nested send. `send` is synchronous on the main actor and nothing in it stops a second call
/// before the first returns. The closure a receiver gets is `async`, so a handler cannot await it;
/// a response sent through it runs after the outer `send` returned. A receiver (or a hand-written
/// `performing` closure) that holds the session itself can call `send` directly. The code then
/// re-enters: it does not queue and does not throw. The inner send takes its step on the machine as
/// it is committed at that moment, commits, delivers all its own requests and returns; then the
/// outer send goes on where it was. The model keeps the counters of each suspended send on a stack.
/// - Inside a delivery: the inner send's requests arrive between the outer send's request that
///   caused it and the outer send's next request.
/// - Inside a step: the outer send made its copy before the inner send committed, so the outer
///   commit replaces the inner one. The model allows this order because the code does.
///
/// The session cannot be released while a send is in flight: the caller holds it. A send after
/// release finds no session, and a send that finds no receiver changes nothing, so `refuse` is
/// one action for both. `close()` removes the receiver and can run inside a step or a delivery, so
/// `refuse` is possible in every phase; it leaves the counters of the send in flight as they are.
///
/// A suspended send that already delivered a request was delivering; one that delivered none was
/// in its step. `begin` keeps that true: a send cannot start between a commit and the first
/// delivery, because no user code runs there.
@TLAModel
enum EffectDelivery {
    /// The phase of the innermost send in flight.
    enum Phase: String, CaseIterable, Sendable { case idle, stepping, delivering, released }
    /// How the send that ended last ended.
    enum Outcome: String, CaseIterable, Sendable { case none, delivered, rejected, cancelled }

    struct State {
        var phase: Phase = .idle
        var outcome: Outcome = .none
        /// Requests the innermost send's step has issued.
        var issued: Int = 0
        /// Requests of the innermost send that were handed to the receiver. The next one is number `delivered + 1`.
        var delivered: Int = 0
        /// The two counters of the send that ended last, as they were when it ended.
        var lastIssued: Int = 0
        var lastDelivered: Int = 0
        /// The counters of each send that waits for a nested send to return, the outermost first.
        var outerIssued: [Int] = []
        var outerDelivered: [Int] = []
    }

    enum Action: String, CaseIterable, Sendable {
        case begin, issue, rejectStep, commit, deliver, finish, refuse, release
    }

    /// The most requests one step may issue and the most sends that may wait for a nested one.
    /// A check instance binds small values; the session binds `Int.max`.
    struct Configuration: Sendable {
        let maximumRequests: Int
        let maximumNesting: Int
    }

    static let spec: TLASpec = #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
        Assume(config.maximumRequests > 0)
        Assume(config.maximumNesting >= 0)

        Do(Action.begin, when: state.phase == .idle
            || (state.outerIssued.count < config.maximumNesting
                && (state.phase == .stepping || (state.phase == .delivering && state.delivered > 0)))) {
            If(state.phase != .idle) {
                state.outerIssued.append(state.issued)
                state.outerDelivered.append(state.delivered)
            }
            state.phase.set(.stepping)
            state.issued.set(0)
            state.delivered.set(0)
        }
        Do(Action.issue, when: state.phase == .stepping && state.issued < config.maximumRequests) {
            state.issued += 1
        }
        Do(Action.rejectStep, when: state.phase == .stepping) {
            state.outcome.set(.rejected)
            state.lastIssued.set(state.issued)
            state.lastDelivered.set(state.delivered)
            If(state.outerIssued.isEmpty) {
                state.phase.set(.idle)
                state.issued.set(0)
                state.delivered.set(0)
            } else: {
                state.issued.set(state.outerIssued[state.outerIssued.count])
                state.delivered.set(state.outerDelivered[state.outerDelivered.count])
                If(state.delivered > 0) {
                    state.phase.set(.delivering)
                }
                state.outerIssued.set(state.outerIssued.removing(at: state.outerIssued.count))
                state.outerDelivered.set(state.outerDelivered.removing(at: state.outerDelivered.count))
            }
        }
        Do(Action.commit, when: state.phase == .stepping) {
            state.phase.set(.delivering)
        }
        Do(Action.deliver, when: state.phase == .delivering && state.delivered < state.issued) {
            state.delivered += 1
        }
        Do(Action.finish, when: state.phase == .delivering && state.delivered == state.issued) {
            state.outcome.set(.delivered)
            state.lastIssued.set(state.issued)
            state.lastDelivered.set(state.delivered)
            If(state.outerIssued.isEmpty) {
                state.phase.set(.idle)
                state.issued.set(0)
                state.delivered.set(0)
            } else: {
                state.issued.set(state.outerIssued[state.outerIssued.count])
                state.delivered.set(state.outerDelivered[state.outerDelivered.count])
                If(state.delivered == 0) {
                    state.phase.set(.stepping)
                }
                state.outerIssued.set(state.outerIssued.removing(at: state.outerIssued.count))
                state.outerDelivered.set(state.outerDelivered.removing(at: state.outerDelivered.count))
            }
        }
        // A closed session refuses a send in any phase: a receiver can close it inside a delivery.
        Do(Action.refuse) {
            state.outcome.set(.cancelled)
            state.lastIssued.set(0)
            state.lastDelivered.set(0)
        }
        Do(Action.release, when: state.phase == .idle) {
            state.phase.set(.released)
        }

        Invariant("bounded") {
            state.issued <= config.maximumRequests
            state.outerIssued.count <= config.maximumNesting
            state.outerIssued.count == state.outerDelivered.count
        }
        Invariant("deliveredInIssueOrder") {
            state.delivered <= state.issued
        }
        Invariant("nothingIsDeliveredBeforeTheCommit") {
            state.phase != .stepping || state.delivered == 0
        }
        Invariant("noSendInFlightOwesNothing") {
            (state.phase != .idle && state.phase != .released)
                || (state.issued == 0 && state.delivered == 0 && state.outerIssued.isEmpty)
        }
        Invariant("rejectedStepDeliveredNothing") {
            state.outcome != .rejected || state.lastDelivered == 0
        }
        Invariant("returnedSendDeliveredEveryRequest") {
            state.outcome != .delivered || state.lastDelivered == state.lastIssued
        }
        Invariant("refusedSendIssuedNothing") {
            state.outcome != .cancelled || (state.lastIssued == 0 && state.lastDelivered == 0)
        }
        Invariant("nothingEndedMeansNothingRecorded") {
            state.outcome != .none || (state.lastIssued == 0 && state.lastDelivered == 0)
        }
    }
}
