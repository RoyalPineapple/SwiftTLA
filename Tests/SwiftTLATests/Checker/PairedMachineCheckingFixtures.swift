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
struct LendingDesk {
    @TLAModel(effects: DeskEffect.self)
    struct Desk {
        enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case closed, open
            static var defaultValue: Self { .closed }
            static let finiteValues = allCases
        }

        fileprivate(set) var phase: Phase = .closed

        @Action("open") mutating func open() throws {
            try require(phase == .closed)
            phase = .open
        }

        @Action("close") mutating func close() throws {
            try require(phase == .open)
            phase = .closed
            effects.notice()
            effects.recall()
        }

        @Action("requested") mutating func requested() {
            if phase == .open {
                effects.lend()
            } else {
                effects.recall()
            }
        }

        @Reachable("canOpen") var canOpen: Bool { phase == .open }
    }

    @TLAModel(effects: BorrowerEffects.self)
    struct Borrower {
        enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case idle, waiting, holding
            static var defaultValue: Self { .idle }
            static let finiteValues = allCases
        }

        fileprivate(set) var phase: Phase = .idle

        @Action("request") mutating func request() throws {
            try require(phase == .idle)
            phase = .waiting
            effects.request()
        }

        @Action("received") mutating func received() throws {
            try require(phase == .waiting)
            phase = .holding
        }

        @Action("giveBack") mutating func giveBack() throws {
            try require(phase != .idle)
            phase = .idle
            effects.dropOff()
        }

        @Reachable("canHold") var canHold: Bool { phase == .holding }
    }

    @PairBuilder
    static func pair(desk: MachineInPair<Desk>, borrower: MachineInPair<Borrower>, link: PairLink) -> [any PairComponent] {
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

/// THE SEEDED DEFECT: the same pair, but `close` does not recall the book.
/// Each model alone still passes its own checks. Only the pair shows that a borrower keeps a book of a closed desk.
@TLAModel
struct LendingDeskWithoutRecall {
    @TLAModel(effects: DeskEffect.self)
    struct Desk {
        enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case closed, open
            static var defaultValue: Self { .closed }
            static let finiteValues = allCases
        }

        fileprivate(set) var phase: Phase = .closed

        @Action("open") mutating func open() throws {
            try require(phase == .closed)
            phase = .open
        }

        @Action("close") mutating func close() throws {
            try require(phase == .open)
            phase = .closed
            effects.notice()
        }

        @Action("requested") mutating func requested() {
            if phase == .open {
                effects.lend()
            } else {
                effects.recall()
            }
        }

        @Invariant("HasKnownPhase") var knownPhase: Bool { phase == .closed || phase == .open }

        @Reachable("canOpen") var canOpen: Bool { phase == .open }
    }

    @TLAModel(effects: BorrowerEffects.self)
    struct Borrower {
        enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case idle, waiting, holding
            static var defaultValue: Self { .idle }
            static let finiteValues = allCases
        }

        fileprivate(set) var phase: Phase = .idle

        @Action("request") mutating func request() throws {
            try require(phase == .idle)
            phase = .waiting
            effects.request()
        }

        @Action("received") mutating func received() throws {
            try require(phase == .waiting)
            phase = .holding
        }

        @Action("giveBack") mutating func giveBack() throws {
            try require(phase != .idle)
            phase = .idle
            effects.dropOff()
        }

        @Invariant("HasKnownPhase") var knownPhase: Bool { phase == .idle || phase == .waiting || phase == .holding }

        @Reachable("canHold") var canHold: Bool { phase == .holding }
    }

    @PairBuilder
    static func pair(desk: MachineInPair<Desk>, borrower: MachineInPair<Borrower>, link: PairLink) -> [any PairComponent] {
        Deliver(borrower.effects.request, to: desk, as: .requested)
        // A borrower who is already idle drops the recall.
        Deliver(desk.effects.recall, to: borrower, as: .giveBack, unaccepted: .discard)

        Always("HeldBookNeedsOpenDesk") {
            !link.isQuiet || borrower.state.phase == .idle || desk.state.phase == .open
        }
        Invariant("DeskHasKnownPhase") { desk.state.phase == .closed || desk.state.phase == .open }
    }
}

/// The same pair, but the recall wire does not discard: a recall that reaches an idle borrower is a failure.
@TLAModel
struct LendingDeskReportingUnaccepted {
    @TLAModel(effects: DeskEffect.self)
    struct Desk {
        enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case closed, open
            static var defaultValue: Self { .closed }
            static let finiteValues = allCases
        }

        fileprivate(set) var phase: Phase = .closed

        @Action("open") mutating func open() throws {
            try require(phase == .closed)
            phase = .open
        }

        @Action("close") mutating func close() throws {
            try require(phase == .open)
            phase = .closed
            effects.notice()
            effects.recall()
        }

        @Action("requested") mutating func requested() {
            if phase == .open {
                effects.lend()
            } else {
                effects.recall()
            }
        }

        @Reachable("canOpen") var canOpen: Bool { phase == .open }
    }

    @TLAModel(effects: BorrowerEffects.self)
    struct Borrower {
        enum Phase: String, CaseIterable, FiniteTLAValueDomain {
            case idle, waiting, holding
            static var defaultValue: Self { .idle }
            static let finiteValues = allCases
        }

        fileprivate(set) var phase: Phase = .idle

        @Action("request") mutating func request() throws {
            try require(phase == .idle)
            phase = .waiting
            effects.request()
        }

        @Action("received") mutating func received() throws {
            try require(phase == .waiting)
            phase = .holding
        }

        @Action("giveBack") mutating func giveBack() throws {
            try require(phase != .idle)
            phase = .idle
            effects.dropOff()
        }

        @Reachable("canHold") var canHold: Bool { phase == .holding }
    }

    @PairBuilder
    static func pair(desk: MachineInPair<Desk>, borrower: MachineInPair<Borrower>, link: PairLink) -> [any PairComponent] {
        Deliver(borrower.effects.request, to: desk, as: .requested)
        Deliver(desk.effects.recall, to: borrower, as: .giveBack)

        Reachable("messageWaits") { !link.isQuiet }
    }
}

@TLAEffects
enum MeterEffect: Hashable, Sendable {
    case reading(value: Int)
}

/// A meter sends two readings in one step. The log keeps the last two readings it took, in order.
@TLAModel
struct MeterAndLog {
    @TLAModel(effects: MeterEffect.self)
    struct Meter {
        fileprivate(set) var ticks: Int = 0

        @Action("tick") mutating func tick() throws {
            try require(ticks < 2)
            ticks += 1
            effects.reading(value: ticks * 10 + 1)
            effects.reading(value: ticks * 10 + 2)
        }
    }

    @TLAModel
    struct Log {
        fileprivate(set) var previous: Int = 0
        fileprivate(set) var last: Int = 0

        @Action("record") mutating func record(@In(1...22) value: Int) {
            previous = last
            last = value
        }
    }

    @PairBuilder
    static func pair(meter: MachineInPair<Meter>, log: MachineInPair<Log>, link: PairLink) -> [any PairComponent] {
        Deliver(meter.effects.reading, to: log, as: Log.Action.Delivery.record)
        Reachable("readInOrder") { log.state.previous == 21 && log.state.last == 22 && link.isQuiet }
    }
}

@TLAModel
struct MisleadingMeterAndLog {
    @TLAModel(effects: MeterEffect.self)
    struct Meter {
        fileprivate(set) var ticked: Bool = false

        @Action("tick") mutating func tick() throws {
            try require(!ticked)
            ticked = true
            effects.reading(value: 11)
            effects.reading(value: 12)
        }
    }

    @TLAModel
    struct Log {
        fileprivate(set) var previous: Int = 0
        fileprivate(set) var last: Int = 0

        @Action("StoreReading") mutating func record(@In(11...12) value: Int) {
            previous = last
            last = value
        }

        @Action("DiscardReading") mutating func discard(@In(11...12) value: Int) {
            previous = last
            last = 0 - value
        }
    }

    @PairBuilder
    static func pair(meter: MachineInPair<Meter>, log: MachineInPair<Log>, link: PairLink) -> [any PairComponent] {
        Deliver(meter.effects.reading, to: log, as: Log.Action.Delivery.record)
        Reachable("storedReadings") { link.isQuiet && log.state.previous == 11 && log.state.last == 12 }
    }
}

extension MisleadingMeterAndLog.Log.Action: CustomStringConvertible {
    var description: String { "DiscardReading(value: 0)" }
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
struct QueuePriorityPair {
    @TLAModel(effects: PrioritySenderEffect.self)
    struct Sender {
        fileprivate(set) var started: Bool = false

        @Action("begin") mutating func begin() throws {
            try require(!started)
            started = true
            effects.reading(value: 1)
            effects.reading(value: 2)
        }

        @Action("accepted") mutating func accepted() {
            effects.observedAcknowledgment()
        }
    }

    @TLAModel(effects: PriorityReceiverEffect.self)
    struct Receiver {
        fileprivate(set) var latest: Int = 0
        fileprivate(set) var acceptsSecond: Bool = true

        @Action("refuseSecond") mutating func refuseSecond() throws {
            try require(acceptsSecond)
            acceptsSecond = false
        }

        @Action("record") mutating func record(@In(1...2) value: Int) throws {
            try require(value == 1 || acceptsSecond)
            latest = value
            effects.observedReading(value: value)
            if value == 1 {
                effects.acknowledge()
            }
        }
    }

    @PairBuilder
    static func pair(sender: MachineInPair<Sender>, receiver: MachineInPair<Receiver>, link: PairLink) -> [any PairComponent] {
        Deliver(sender.effects.reading, to: receiver, as: Receiver.Action.Delivery.record)
        Deliver(receiver.effects.acknowledge, to: sender, as: .accepted)
        Reachable("allReadingsDelivered") { link.isQuiet && receiver.state.latest == 2 }
    }
}

@TLAEffects
enum RallyEffect: Hashable, Sendable {
    case ball
}

/// Each player returns every ball, so one serve starts a rally that never ends.
@TLAModel
struct EndlessRally {
    @TLAModel(effects: RallyEffect.self)
    struct Server {
        fileprivate(set) var serves: Int = 0

        @Action("serve") mutating func serve() throws {
            try require(serves < 1)
            serves += 1
            effects.ball()
        }

        @Action("hit") mutating func hit() {
            effects.ball()
        }
    }

    @TLAModel(effects: RallyEffect.self)
    struct Returner {
        fileprivate(set) var ready: Bool = true

        @Action("hit") mutating func hit() throws {
            try require(ready)
            effects.ball()
        }
    }

    @PairBuilder
    static func pair(server: MachineInPair<Server>, returner: MachineInPair<Returner>, link: PairLink) -> [any PairComponent] {
        Deliver(server.effects.ball, to: returner, as: .hit)
        Deliver(returner.effects.ball, to: server, as: .hit)

        Reachable("ballInPlay") { !link.isQuiet && server.state.serves == 1 }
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
