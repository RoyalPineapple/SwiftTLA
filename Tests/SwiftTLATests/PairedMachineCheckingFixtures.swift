import SwiftTLA
import SwiftTLAMacros

@TLAEffects
enum DeskEffect: Hashable, Sendable {
    /// Hands the book over. Not wired: the application does it.
    case lend
    /// Asks for the book back. Wired to the borrower.
    case recall
    /// Puts up the "closed" sign. Not wired.
    case notice
}

@MainActor
@TLAEffects
protocol BorrowerEffects: Sendable {
    /// Asks the desk for the book. Wired to the desk.
    func request()
    /// Puts the book in the return box. Not wired.
    func dropOff()
}

/// A borrower asks a lending desk for a book. The desk lends while it is open and recalls the book when it closes.
///
/// The rule of the pair: when no message waits, a borrower who is not idle needs an open desk.
@TLAModel
enum LendingDesk {
    @TLAModel
    enum Desk {
        enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case closed, open
            static var defaultValue: Self { .closed }
            static let finiteValues = allCases
        }
        struct State { var phase: Phase = Phase.closed }
        enum Action: String, CaseIterable, Sendable { case open, close, requested }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: DeskEffect.self) { state, effects in
                Do(Action.open, when: state.phase == .closed) { state.phase.set(Phase.open) }
                Do(Action.close, when: state.phase == .open) {
                    state.phase.set(Phase.closed)
                    effects.notice()
                    effects.recall()
                }
                Do(Action.requested) {
                    If(state.phase == .open) { effects.lend() } else: { effects.recall() }
                }
                Reachable("canOpen") { state.phase == .open }
            }
        }
    }

    @TLAModel
    enum Borrower {
        enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case idle, waiting, holding
            static var defaultValue: Self { .idle }
            static let finiteValues = allCases
        }
        struct State { var phase: Phase = Phase.idle }
        enum Action: String, CaseIterable, Sendable { case request, received, giveBack }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: BorrowerEffects.self) { state, effects in
                Do(Action.request, when: state.phase == .idle) {
                    state.phase.set(Phase.waiting)
                    effects.request()
                }
                Do(Action.received, when: state.phase == .waiting) { state.phase.set(Phase.holding) }
                Do(Action.giveBack, when: state.phase != .idle) {
                    state.phase.set(Phase.idle)
                    effects.dropOff()
                }
                Reachable("canHold") { state.phase == .holding }
            }
        }
    }

    static var spec: TLASpec {
        #spec(running: Desk.self, Borrower.self) { desk, borrower, link in
            Deliver(borrower.effects.request, to: desk, as: .requested)
            // A borrower who is already idle drops the recall.
            Deliver(desk.effects.recall, to: borrower, as: .giveBack, unaccepted: .discard)

            let live = borrower.state.phase != .idle

            Always("HeldBookNeedsOpenDesk") { !link.isQuiet || !live || desk.state.phase == .open }
            Reachable("messageWaits") { !link.isQuiet }
            Reachable("holdsWhileOpen") { borrower.state.phase == .holding && desk.state.phase == .open }
            // Passes because a waiting delivery does happen (deliveries are fair by default).
            // Without that promise it fails: after `close`, the recall could wait forever while nothing else moves.
            LeadsTo("RecallArrives", live && desk.state.phase == .closed, !live || desk.state.phase == .open)
        }
    }
}

/// THE SEEDED DEFECT: the same pair, but `close` does not recall the book.
/// Each model alone still passes its own checks. Only the pair shows that a borrower keeps a book of a closed desk.
@TLAModel
enum LendingDeskWithoutRecall {
    @TLAModel
    enum Desk {
        enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case closed, open
            static var defaultValue: Self { .closed }
            static let finiteValues = allCases
        }
        struct State { var phase: Phase = Phase.closed }
        enum Action: String, CaseIterable, Sendable { case open, close, requested }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: DeskEffect.self) { state, effects in
                Do(Action.open, when: state.phase == .closed) { state.phase.set(Phase.open) }
                Do(Action.close, when: state.phase == .open) {
                    state.phase.set(Phase.closed)
                    effects.notice()
                }
                Do(Action.requested) {
                    If(state.phase == .open) { effects.lend() } else: { effects.recall() }
                }
                Invariant("HasKnownPhase") { state.phase == .closed || state.phase == .open }
                Reachable("canOpen") { state.phase == .open }
            }
        }
    }

    @TLAModel
    enum Borrower {
        enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case idle, waiting, holding
            static var defaultValue: Self { .idle }
            static let finiteValues = allCases
        }
        struct State { var phase: Phase = Phase.idle }
        enum Action: String, CaseIterable, Sendable { case request, received, giveBack }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: BorrowerEffects.self) { state, effects in
                Do(Action.request, when: state.phase == .idle) {
                    state.phase.set(Phase.waiting)
                    effects.request()
                }
                Do(Action.received, when: state.phase == .waiting) { state.phase.set(Phase.holding) }
                Do(Action.giveBack, when: state.phase != .idle) {
                    state.phase.set(Phase.idle)
                    effects.dropOff()
                }
                Invariant("HasKnownPhase") { state.phase == .idle || state.phase == .waiting || state.phase == .holding }
                Reachable("canHold") { state.phase == .holding }
            }
        }
    }

    static var spec: TLASpec {
        #spec(running: Desk.self, Borrower.self) { desk, borrower, link in
            Deliver(borrower.effects.request, to: desk, as: .requested)
            // A borrower who is already idle drops the recall.
            Deliver(desk.effects.recall, to: borrower, as: .giveBack, unaccepted: .discard)

            Always("HeldBookNeedsOpenDesk") {
                !link.isQuiet || borrower.state.phase == .idle || desk.state.phase == .open
            }
            Invariant("DeskHasKnownPhase") { desk.state.phase == .closed || desk.state.phase == .open }
        }
    }
}

/// The same pair, but the recall wire does not discard: a recall that reaches an idle borrower is a failure.
@TLAModel
enum LendingDeskReportingUnaccepted {
    @TLAModel
    enum Desk {
        enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case closed, open
            static var defaultValue: Self { .closed }
            static let finiteValues = allCases
        }
        struct State { var phase: Phase = Phase.closed }
        enum Action: String, CaseIterable, Sendable { case open, close, requested }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: DeskEffect.self) { state, effects in
                Do(Action.open, when: state.phase == .closed) { state.phase.set(Phase.open) }
                Do(Action.close, when: state.phase == .open) {
                    state.phase.set(Phase.closed)
                    effects.notice()
                    effects.recall()
                }
                Do(Action.requested) {
                    If(state.phase == .open) { effects.lend() } else: { effects.recall() }
                }
                Reachable("canOpen") { state.phase == .open }
            }
        }
    }

    @TLAModel
    enum Borrower {
        enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case idle, waiting, holding
            static var defaultValue: Self { .idle }
            static let finiteValues = allCases
        }
        struct State { var phase: Phase = Phase.idle }
        enum Action: String, CaseIterable, Sendable { case request, received, giveBack }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: BorrowerEffects.self) { state, effects in
                Do(Action.request, when: state.phase == .idle) {
                    state.phase.set(Phase.waiting)
                    effects.request()
                }
                Do(Action.received, when: state.phase == .waiting) { state.phase.set(Phase.holding) }
                Do(Action.giveBack, when: state.phase != .idle) {
                    state.phase.set(Phase.idle)
                    effects.dropOff()
                }
                Reachable("canHold") { state.phase == .holding }
            }
        }
    }

    static var spec: TLASpec {
        #spec(running: Desk.self, Borrower.self) { desk, borrower, link in
            Deliver(borrower.effects.request, to: desk, as: .requested)
            Deliver(desk.effects.recall, to: borrower, as: .giveBack)

            Reachable("messageWaits") { !link.isQuiet }
        }
    }
}

@TLAEffects
enum MeterEffect: Hashable, Sendable {
    case reading(value: Int)
}

/// A meter sends two readings in one step. The log keeps the last two readings it took, in order.
@TLAModel
enum MeterAndLog {
    @TLAModel
    enum Meter {
        struct State { var ticks: Int = 0 }
        enum Action: String, CaseIterable, Sendable { case tick }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: MeterEffect.self) { state, effects in
                Do(Action.tick, when: state.ticks < 2) {
                    state.ticks.set(state.ticks + 1)
                    effects.reading(value: state.ticks * 10 + 1)
                    effects.reading(value: state.ticks * 10 + 2)
                }
            }
        }
    }

    @TLAModel
    enum Log {
        struct State {
            var previous: Int = 0
            var last: Int = 0
        }
        enum Action: Hashable, Sendable { case record(value: Int) }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self) { state in
                Do(Action.Label.record, over: IntRange(1, through: 22)) { value in
                    state.previous.set(state.last)
                    state.last.set(value)
                }
            }
        }
    }

    static var spec: TLASpec {
        #spec(running: Meter.self, Log.self) { meter, log, link in
            Deliver(meter.effects.reading, to: log, as: Log.Action.Delivery.record)

            Reachable("readInOrder") { log.state.previous == 21 && log.state.last == 22 && link.isQuiet }
        }
    }
}

@TLAModel
enum MisleadingMeterAndLog {
    @TLAModel
    enum Meter {
        struct State { var ticked = false }
        enum Action: String, CaseIterable, Sendable { case tick }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: MeterEffect.self) { state, effects in
                Do(Action.tick, when: !state.ticked) {
                    state.ticked.set(true)
                    effects.reading(value: 11)
                    effects.reading(value: 12)
                }
            }
        }
    }

    @TLAModel
    enum Log {
        struct State {
            var previous: Int = 0
            var last: Int = 0
        }

        enum Action: Hashable, Sendable, CustomStringConvertible {
            @TLAName("StoreReading") case record(value: Int)
            @TLAName("DiscardReading") case discard(value: Int)

            var description: String { "DiscardReading(value: 0)" }
        }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self) { state in
                Do(Action.Label.record, over: IntRange(11, through: 12)) { value in
                    state.previous.set(state.last)
                    state.last.set(value)
                }
                Do(Action.Label.discard, over: IntRange(11, through: 12)) { value in
                    state.previous.set(state.last)
                    state.last.set(0 - value)
                }
            }
        }
    }

    static var spec: TLASpec {
        #spec(running: Meter.self, Log.self) { meter, log, link in
            Deliver(meter.effects.reading, to: log, as: Log.Action.Delivery.record)
            Reachable("storedReadings") { link.isQuiet && log.state.previous == 11 && log.state.last == 12 }
        }
    }
}

@TLAEffects
enum PrioritySenderEffect: Hashable, Sendable {
    case reading(value: Int)
    case observedAcknowledgment
}

@TLAEffects
enum PriorityReceiverEffect: Hashable, Sendable {
    case acknowledge
    case observedReading(value: Int)
}

@TLAModel
enum QueuePriorityPair {
    @TLAModel
    enum Sender {
        struct State { var started = false }
        enum Action: String, CaseIterable, Sendable { case begin, accepted }

        static let spec: TLASpec = #spec(State.self, actions: Action.self, effects: PrioritySenderEffect.self) { state, effects in
            Do(Action.begin, when: !state.started) {
                state.started.set(true)
                effects.reading(value: 1)
                effects.reading(value: 2)
            }
            Do(Action.accepted) { effects.observedAcknowledgment() }
        }
    }

    @TLAModel
    enum Receiver {
        struct State { var latest = 0 }
        enum Action: Hashable, Sendable { case record(value: Int) }

        static let spec: TLASpec = #spec(State.self, actions: Action.self, effects: PriorityReceiverEffect.self) { state, effects in
            Do(Action.Label.record, over: IntRange(1, through: 2)) { value in
                state.latest.set(value)
                effects.observedReading(value: value)
                If(value == 1) { effects.acknowledge() }
            }
        }
    }

    static var spec: TLASpec {
        #spec(running: Sender.self, Receiver.self) { sender, receiver, link in
            Deliver(sender.effects.reading, to: receiver, as: Receiver.Action.Delivery.record)
            Deliver(receiver.effects.acknowledge, to: sender, as: .accepted)
            Reachable("allReadingsDelivered") { link.isQuiet && receiver.state.latest == 2 }
        }
    }
}

@TLAEffects
enum RallyEffect: Hashable, Sendable {
    case ball
}

/// Each player returns every ball, so one serve starts a rally that never ends.
@TLAModel
enum EndlessRally {
    @TLAModel
    enum Server {
        struct State { var serves: Int = 0 }
        enum Action: String, CaseIterable, Sendable { case serve, hit }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: RallyEffect.self) { state, effects in
                Do(Action.serve, when: state.serves < 1) {
                    state.serves.set(state.serves + 1)
                    effects.ball()
                }
                Do(Action.hit) { effects.ball() }
            }
        }
    }

    @TLAModel
    enum Returner {
        struct State { var ready: Bool = true }
        enum Action: String, CaseIterable, Sendable { case hit }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: RallyEffect.self) { state, effects in
                Do(Action.hit, when: state.ready) { effects.ball() }
            }
        }
    }

    static var spec: TLASpec {
        #spec(running: Server.self, Returner.self) { server, returner, link in
            Deliver(server.effects.ball, to: returner, as: .hit)
            Deliver(returner.effects.ball, to: server, as: .hit)

            Reachable("ballInPlay") { !link.isQuiet && server.state.serves == 1 }
        }
    }
}

/// What the application's receivers of a lending desk were asked to do, in order.
@MainActor
final class LendingLog {
    var events: [String] = []
}

@MainActor
struct BorrowerDriver: BorrowerEffects {
    let log: LendingLog

    func request() { log.events.append("borrower.request") }
    func dropOff() { log.events.append("borrower.dropOff") }
}
