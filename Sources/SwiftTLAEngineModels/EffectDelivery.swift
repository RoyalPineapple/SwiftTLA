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
struct EffectDelivery {
    /// The phase of the innermost send in flight.
    enum Phase: String, CaseIterable, Sendable { case idle, stepping, delivering, released }
    /// How the send that ended last ended.
    enum Outcome: String, CaseIterable, Sendable { case none, delivered, rejected, cancelled }

    /// The most requests one step may issue and the most sends that may wait for a nested one.
    /// A check instance binds small values; the session binds `Int.max`.
    let maximumRequests: Int
    let maximumNesting: Int

    private(set) var phase: Phase = .idle
    private(set) var outcome: Outcome = .none
    /// Requests the innermost send's step has issued.
    private(set) var issued: Int = 0
    /// Requests of the innermost send that were handed to the receiver. The next one is number `delivered + 1`.
    private(set) var delivered: Int = 0
    /// The two counters of the send that ended last, as they were when it ended.
    private(set) var lastIssued: Int = 0
    private(set) var lastDelivered: Int = 0
    /// The counters of each send that waits for a nested send to return, the outermost first.
    private(set) var outerIssued: [Int] = []
    private(set) var outerDelivered: [Int] = []

    @Assumption var positiveMaximumRequests: Bool { maximumRequests > 0 }
    @Assumption var nonnegativeMaximumNesting: Bool { maximumNesting >= 0 }

    @Action("begin") mutating func begin() throws {
        try require(phase == .idle || (outerIssued.count < maximumNesting
            && (phase == .stepping || (phase == .delivering && delivered > 0))))
        if phase != .idle {
            outerIssued.append(issued)
            outerDelivered.append(delivered)
        }
        phase = .stepping
        issued = 0
        delivered = 0
    }

    @Action("issue") mutating func issue() throws {
        try require(phase == .stepping && issued < maximumRequests)
        issued += 1
    }

    @Action("rejectStep") mutating func rejectStep() throws {
        try require(phase == .stepping)
        outcome = .rejected
        lastIssued = issued
        lastDelivered = delivered
        if outerIssued.isEmpty {
            phase = .idle
            issued = 0
            delivered = 0
        } else {
            let issuedIndex = outerIssued.count - 1
            issued = outerIssued[issuedIndex]
            let deliveredIndex = outerDelivered.count - 1
            delivered = outerDelivered[deliveredIndex]
            if delivered > 0 {
                phase = .delivering
            }
            outerIssued.remove(at: issuedIndex)
            outerDelivered.remove(at: deliveredIndex)
        }
    }

    @Action("commit") mutating func commit() throws {
        try require(phase == .stepping)
        phase = .delivering
    }

    @Action("deliver") mutating func deliver() throws {
        try require(phase == .delivering && delivered < issued)
        delivered += 1
    }

    @Action("finish") mutating func finish() throws {
        try require(phase == .delivering && delivered == issued)
        outcome = .delivered
        lastIssued = issued
        lastDelivered = delivered
        if outerIssued.isEmpty {
            phase = .idle
            issued = 0
            delivered = 0
        } else {
            let issuedIndex = outerIssued.count - 1
            issued = outerIssued[issuedIndex]
            let deliveredIndex = outerDelivered.count - 1
            delivered = outerDelivered[deliveredIndex]
            if delivered == 0 {
                phase = .stepping
            }
            outerIssued.remove(at: issuedIndex)
            outerDelivered.remove(at: deliveredIndex)
        }
    }

    // A closed session refuses a send in any phase: a receiver can close it inside a delivery.
    @Action("refuse") mutating func refuse() {
        outcome = .cancelled
        lastIssued = 0
        lastDelivered = 0
    }

    @Action("release") mutating func release() throws {
        try require(phase == .idle)
        phase = .released
    }

    @Invariant("bounded") var bounded: Bool {
        issued <= maximumRequests && outerIssued.count <= maximumNesting && outerIssued.count == outerDelivered.count
    }

    @Invariant("deliveredInIssueOrder") var deliveredInIssueOrder: Bool {
        delivered <= issued
    }

    @Invariant("nothingIsDeliveredBeforeTheCommit") var nothingIsDeliveredBeforeTheCommit: Bool {
        phase != .stepping || delivered == 0
    }

    @Invariant("noSendInFlightOwesNothing") var noSendInFlightOwesNothing: Bool {
        (phase != .idle && phase != .released) || (issued == 0 && delivered == 0 && outerIssued.isEmpty)
    }

    @Invariant("rejectedStepDeliveredNothing") var rejectedStepDeliveredNothing: Bool {
        outcome != .rejected || lastDelivered == 0
    }

    @Invariant("returnedSendDeliveredEveryRequest") var returnedSendDeliveredEveryRequest: Bool {
        outcome != .delivered || lastDelivered == lastIssued
    }

    @Invariant("refusedSendIssuedNothing") var refusedSendIssuedNothing: Bool {
        outcome != .cancelled || (lastIssued == 0 && lastDelivered == 0)
    }

    @Invariant("nothingEndedMeansNothingRecorded") var nothingEndedMeansNothingRecorded: Bool {
        outcome != .none || (lastIssued == 0 && lastDelivered == 0)
    }
}
