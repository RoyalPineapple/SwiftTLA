import SwiftTLA
import SwiftTLAMacros

// A borrower asks a lending desk for a book. The desk lends while it is open and recalls the book when it closes.
// Each lending model holds the desk and the borrower as members; the claim over both is the model's own.

@Effects enum DeskOut: Hashable, Sendable { case lend, recall, notice }
@Effects enum BorrowerOut: Hashable, Sendable { case request, dropOff }

@TLAModel(effects: BorrowerOut.self)
struct LendingBorrower {
    enum Phase: String, CaseIterable, FiniteTLAValueDomain {
        case idle, waiting, holding
        static var defaultValue: Self { .idle }
        static let finiteValues = allCases
    }

    fileprivate(set) var phase: Phase = .idle

    @Action mutating func ask() throws {
        try #when(phase == .idle)
        phase = .waiting
        effects.request()
    }

    @Action mutating func received() throws {
        try #when(phase == .waiting)
        phase = .holding
    }

    /// A recall that reaches a borrower who is already idle changes nothing: the borrower takes every recall.
    @Action mutating func giveBack() {
        if phase != .idle {
            phase = .idle
            effects.dropOff()
        }
    }

    @Invariant var knownPhase: Bool { phase == .idle || phase == .waiting || phase == .holding }
    @Reachable var canHold: Bool { phase == .holding }
}

/// The desk takes every message: opening an open desk or closing a closed one changes nothing. A message it refused
/// would wait at the front of its door and hold back every message behind it, a recall included.
@TLAModel(effects: DeskOut.self)
struct RecallingDesk {
    fileprivate(set) var isOpen = false

    @Action mutating func open() {
        isOpen = true
    }

    @Action mutating func close() {
        if isOpen {
            isOpen = false
            effects.notice()
            effects.recall()
        }
    }

    @Action mutating func requested() {
        if isOpen {
            effects.lend()
        } else {
            effects.recall()
        }
    }

    @Reachable var canOpen: Bool { isOpen }
}

/// THE SEEDED DEFECT: the same desk, but `close` does not recall the book. Alone it passes its own checks.
@TLAModel(effects: DeskOut.self)
struct ForgetfulDesk {
    fileprivate(set) var isOpen = false

    @Action mutating func open() throws {
        try #when(!isOpen)
        isOpen = true
    }

    @Action mutating func close() throws {
        try #when(isOpen)
        isOpen = false
        effects.notice()
    }

    @Action mutating func requested() {
        if isOpen {
            effects.lend()
        } else {
            effects.recall()
        }
    }

    @Reachable var canOpen: Bool { isOpen }
}

@Effects enum LendingOut: Hashable, Sendable { case lend, notice, dropOff }

/// The desk and the borrower checked together. The desk is linked: what the counter sends it waits at its door, and
/// what it says waits for the counter. When no message waits, a borrower who is not idle needs an open desk.
@TLAModel(effects: LendingOut.self)
struct LendingCounter {
    @Linked(capacity: 2) var desk = RecallingDesk()
    @Owned private(set) var borrower = LendingBorrower()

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
    private mutating func borrowerSaid(_ output: BorrowerOut) throws {
        switch output {
        case .request: try $desk.send(.requested)
        case .dropOff: effects.dropOff()
        }
    }

    /// A closing desk says two things at once: its queue holds two.
    @Outputs(of: \Self.$desk)
    private mutating func deskSaid(_ output: DeskOut) {
        switch output {
        case .lend: effects.lend()
        case .recall: borrower.giveBack()
        case .notice: effects.notice()
        }
    }

    @Invariant var heldBookNeedsOpenDesk: Bool {
        !pendingDeliveries.isEmpty || borrower.phase == .idle || look($desk.isOpen)
    }

    /// Holds because every wire is weakly fair: the recall that a closing desk sends does arrive.
    @Temporal var recallArrives: TemporalProperty {
        .leadsTo(borrower.phase != .idle && !look($desk.isOpen), borrower.phase == .idle || look($desk.isOpen))
    }
}

/// The same counter with the desk that forgets to recall.
@TLAModel(effects: LendingOut.self)
struct ForgetfulLendingCounter {
    @Linked(capacity: 2) var desk = ForgetfulDesk()
    @Owned private(set) var borrower = LendingBorrower()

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
    private mutating func borrowerSaid(_ output: BorrowerOut) throws {
        switch output {
        case .request: try $desk.send(.requested)
        case .dropOff: effects.dropOff()
        }
    }

    /// A closing desk says two things at once: its queue holds two.
    @Outputs(of: \Self.$desk)
    private mutating func deskSaid(_ output: DeskOut) {
        switch output {
        case .lend: effects.lend()
        case .recall: borrower.giveBack()
        case .notice: effects.notice()
        }
    }

    @Invariant var heldBookNeedsOpenDesk: Bool {
        !pendingDeliveries.isEmpty || borrower.phase == .idle || look($desk.isOpen)
    }
}

@Effects enum RallyOut: Hashable, Sendable { case ball }

@TLAModel(effects: RallyOut.self)
struct RallyServer {
    fileprivate(set) var serves = 0

    @Action mutating func serve() throws {
        try #when(serves < 1)
        serves += 1
        effects.ball()
    }

    @Action mutating func hit() {
        effects.ball()
    }
}

@TLAModel(effects: RallyOut.self)
struct RallyReturner {
    fileprivate(set) var ready = true

    @Action mutating func hit() throws {
        try #when(ready)
        effects.ball()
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
    private mutating func serverSaid(_ output: RallyOut) throws {
        switch output {
        case .ball: try $returner.send(.hit)
        }
    }

    @Outputs(of: \Self.$returner)
    private mutating func returnerSaid(_ output: RallyOut) throws {
        switch output {
        case .ball: try $server.send(.hit)
        }
    }
}
