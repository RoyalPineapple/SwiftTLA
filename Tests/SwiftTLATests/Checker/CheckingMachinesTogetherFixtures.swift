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

@TLAModel(effects: DeskOut.self)
struct RecallingDesk {
    fileprivate(set) var isOpen = false

    @Action mutating func open() throws {
        try #when(!isOpen)
        isOpen = true
    }

    @Action mutating func close() throws {
        try #when(isOpen)
        isOpen = false
        effects.notice()
        effects.recall()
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

/// The desk and the borrower checked together. When no message waits, a borrower who is not idle needs an open desk.
@TLAModel
struct LendingCounter {
    @Owned private(set) var desk = RecallingDesk()
    @Owned private(set) var borrower = LendingBorrower()

    @Wiring var wires: Wires<Self> {
        Wire(\.borrower, .request, to: \.desk, .requested)
        Wire(\.desk, .recall, to: \.borrower, .giveBack)
        Passthrough(\.desk, .open)
        Passthrough(\.desk, .close)
        Passthrough(\.borrower, .ask)
        Passthrough(\.borrower, .received)
        Passthrough(\.desk, .lend)
        Passthrough(\.desk, .notice)
        Passthrough(\.borrower, .dropOff)
    }

    @Invariant var heldBookNeedsOpenDesk: Bool {
        !pendingDeliveries.isEmpty || borrower.phase == .idle || desk.isOpen
    }

    /// Holds because every wire is weakly fair: the recall that a closing desk sends does arrive.
    @Temporal var recallArrives: TemporalProperty {
        .leadsTo(borrower.phase != .idle && !desk.isOpen, borrower.phase == .idle || desk.isOpen)
    }
}

/// The same counter with the desk that forgets to recall.
@TLAModel
struct ForgetfulLendingCounter {
    @Owned private(set) var desk = ForgetfulDesk()
    @Owned private(set) var borrower = LendingBorrower()

    @Wiring var wires: Wires<Self> {
        Wire(\.borrower, .request, to: \.desk, .requested)
        Wire(\.desk, .recall, to: \.borrower, .giveBack)
        Passthrough(\.desk, .open)
        Passthrough(\.desk, .close)
        Passthrough(\.borrower, .ask)
        Passthrough(\.borrower, .received)
        Passthrough(\.desk, .lend)
        Passthrough(\.desk, .notice)
        Passthrough(\.borrower, .dropOff)
    }

    @Invariant var heldBookNeedsOpenDesk: Bool {
        !pendingDeliveries.isEmpty || borrower.phase == .idle || desk.isOpen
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

/// Each player returns every ball, on wires that hold two balls each. With two balls waiting each way, each delivery
/// would add a third ball to the other wire, so neither is a step.
@TLAModel
struct StuckRally {
    @Owned private(set) var server = RallyServer()
    @Owned private(set) var returner = RallyReturner()

    @Wiring var wires: Wires<Self> {
        Wire(\.server, .ball, to: \.returner, .hit, capacity: 2, as: "toReturner")
        Wire(\.returner, .ball, to: \.server, .hit, capacity: 2, as: "toServer")
        Passthrough(\.server, .serve)
        Passthrough(\.server, .hit, as: "serverHit")
        Passthrough(\.returner, .hit, as: "returnerHit")
    }
}
