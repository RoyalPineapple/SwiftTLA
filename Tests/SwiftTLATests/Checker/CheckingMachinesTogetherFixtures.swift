import SwiftTLA
import SwiftTLAMacros

// A borrower asks a lending desk for a book. The desk lends while it is open and recalls the book when it closes.
// Each lending model holds the desk and the borrower as members; the claim over both is the model's own.

@TLAModel
struct LendingBorrower {
    @Outputs enum Output: Hashable, Sendable { case request, dropOff }

    enum Phase: String, CaseIterable, FiniteTLAValueDomain {
        case idle, waiting, holding
        static var defaultValue: Self { .idle }
        static let finiteValues = allCases
    }

    fileprivate(set) var phase: Phase = .idle

    @Action mutating func ask() throws {
        try #when(phase == .idle)
        phase = .waiting
        outputs.request()
    }

    @Action mutating func received() throws {
        try #when(phase == .waiting)
        phase = .holding
    }

    /// A recall that reaches a borrower who is already idle changes nothing: the borrower takes every recall.
    @Action mutating func giveBack() {
        if phase != .idle {
            phase = .idle
            outputs.dropOff()
        }
    }

    @Invariant var knownPhase: Bool { phase == .idle || phase == .waiting || phase == .holding }
    @Reachable var canHold: Bool { phase == .holding }
}

/// The desk takes every message: opening an open desk or closing a closed one changes nothing. A desk that refused a
/// message would fail `NoUnacceptedMessage`, as the forgetful desk does.
@TLAModel
struct RecallingDesk {
    @Outputs enum Output: Hashable, Sendable { case lend, recall, notice }

    fileprivate(set) var isOpen = false

    @Action mutating func open() {
        isOpen = true
    }

    @Action mutating func close() {
        if isOpen {
            isOpen = false
            outputs.notice()
            outputs.recall()
        }
    }

    @Action mutating func requested() {
        if isOpen {
            outputs.lend()
        } else {
            outputs.recall()
        }
    }

    @Reachable var canOpen: Bool { isOpen }
}

/// THE SEEDED DEFECT: the same desk, but `close` does not recall the book. Alone it passes its own checks.
@TLAModel
struct ForgetfulDesk {
    @Outputs enum Output: Hashable, Sendable { case lend, recall, notice }

    fileprivate(set) var isOpen = false

    @Action mutating func open() throws {
        try #when(!isOpen)
        isOpen = true
    }

    @Action mutating func close() throws {
        try #when(isOpen)
        isOpen = false
        outputs.notice()
    }

    @Action mutating func requested() {
        if isOpen {
            outputs.lend()
        } else {
            outputs.recall()
        }
    }

    @Reachable var canOpen: Bool { isOpen }
}

/// The desk and the borrower checked together. The desk is linked: what the counter sends it waits at its door, and
/// what it says waits for the counter. When no message waits, a borrower who is not idle needs a delivered loan without a later closure notice.
@TLAModel
struct LendingCounter {
    @Outputs enum Output: Hashable, Sendable { case lend, notice, dropOff }

    @Linked(capacity: 2) var desk = RecallingDesk()
    @Owned private(set) var borrower = LendingBorrower()
    private(set) var loanOutstanding = false

    @Action mutating func open() throws {
        try $desk.send(.open)
    }

    @Action mutating func close() throws {
        try $desk.send(.close)
    }

    @Action mutating func ask() throws {
        try borrower.ask()
    }

    @Action mutating func received() throws {
        try borrower.received()
    }

    @Outputs(of: \Self.borrower)
    private mutating func borrowerSaid(_ output: LendingBorrower.Output) throws {
        switch output {
        case .request: try $desk.send(.requested)
        case .dropOff: outputs.dropOff()
        }
    }

    /// A closing desk says two things at once: its queue holds two.
    @Outputs(of: \Self.$desk)
    private mutating func deskSaid(_ output: RecallingDesk.Output) {
        switch output {
        case .lend:
            loanOutstanding = true
            outputs.lend()
        case .recall:
            loanOutstanding = false
            borrower.giveBack()
        case .notice:
            loanOutstanding = false
            outputs.notice()
        }
    }

    @Invariant var heldBookNeedsLoan: Bool {
        !pendingDeliveries.isEmpty || borrower.phase == .idle || loanOutstanding
    }

    /// Holds because every wire is weakly fair: the recall that a closing desk sends does arrive.
    @Temporal var recallArrives: TemporalProperty {
        .leadsTo(borrower.phase != .idle && !loanOutstanding, borrower.phase == .idle || loanOutstanding)
    }
}

/// The same counter with the desk that forgets to recall.
@TLAModel
struct ForgetfulLendingCounter {
    @Outputs enum Output: Hashable, Sendable { case lend, notice, dropOff }

    @Linked(capacity: 2) var desk = ForgetfulDesk()
    @Owned private(set) var borrower = LendingBorrower()
    private(set) var loanOutstanding = false

    @Action mutating func open() throws {
        try $desk.send(.open)
    }

    @Action mutating func close() throws {
        try $desk.send(.close)
    }

    @Action mutating func ask() throws {
        try borrower.ask()
    }

    @Action mutating func received() throws {
        try borrower.received()
    }

    @Outputs(of: \Self.borrower)
    private mutating func borrowerSaid(_ output: LendingBorrower.Output) throws {
        switch output {
        case .request: try $desk.send(.requested)
        case .dropOff: outputs.dropOff()
        }
    }

    /// A closing desk says two things at once: its queue holds two.
    @Outputs(of: \Self.$desk)
    private mutating func deskSaid(_ output: ForgetfulDesk.Output) {
        switch output {
        case .lend:
            loanOutstanding = true
            outputs.lend()
        case .recall:
            loanOutstanding = false
            borrower.giveBack()
        case .notice:
            loanOutstanding = false
            outputs.notice()
        }
    }

    @Invariant var heldBookNeedsLoan: Bool {
        !pendingDeliveries.isEmpty || borrower.phase == .idle || loanOutstanding
    }
}

@TLAModel
struct RallyServer {
    @Outputs enum Output: Hashable, Sendable { case ball }

    fileprivate(set) var serves = 0

    @Action mutating func serve() throws {
        try #when(serves < 1)
        serves += 1
        outputs.ball()
    }

    @Action mutating func hit() {
        outputs.ball()
    }
}

@TLAModel
struct RallyReturner {
    @Outputs enum Output: Hashable, Sendable { case ball }

    fileprivate(set) var ready = true

    @Action mutating func hit() throws {
        try #when(ready)
        outputs.ball()
    }
}

/// Each player is linked and returns every ball; each player's door and the balls it hits hold two at most. With the
/// queues full each way, each delivery would add a ball where there is no room, so none is a step.
@TLAModel
struct StuckRally {
    @Linked(capacity: 2) var server = RallyServer()
    @Linked(capacity: 2) var returner = RallyReturner()

    @Action mutating func serve() throws {
        try $server.send(.serve)
    }

    @Action mutating func serverHit() throws {
        try $server.send(.hit)
    }

    @Action mutating func returnerHit() throws {
        try $returner.send(.hit)
    }

    @Outputs(of: \Self.$server)
    private mutating func serverSaid(_ output: RallyServer.Output) throws {
        switch output {
        case .ball: try $returner.send(.hit)
        }
    }

    @Outputs(of: \Self.$returner)
    private mutating func returnerSaid(_ output: RallyReturner.Output) throws {
        switch output {
        case .ball: try $server.send(.hit)
        }
    }
}
