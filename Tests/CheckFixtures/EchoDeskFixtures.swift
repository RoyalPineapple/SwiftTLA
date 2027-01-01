import SwiftTLA
import SwiftTLAMacros

/// A member that answers every ring with `done`.
@TLAModel
struct EchoBell {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    @Action mutating func ring() {
        rung = true
        outputs.done()
    }
}

/// The same bell, whose answers the holder only reads: every wait for room ends.
@TLAModel
struct DrainedDesk {
    @Linked var bell = EchoBell()
    @Temporal var roomReturns: TemporalProperty { .alwaysEventually(pendingDeliveries.count < 2) }
    private(set) var heard = 0
    private(set) var tocks = false
    @Fair @Action mutating func tick() { tocks = !tocks }
    @Action mutating func poke() throws {
        try #when(heard < 2)
        try $bell.send(.ring)
    }
    @Outputs(of: \Self.$bell)
    private mutating func bellSaid(_ output: EchoBell.Output) {
        switch output {
        case .done: heard += 1
        }
    }
}

/// Every `done` is answered with another ring, and an input that changes nothing else can always run: the two
/// mailboxes still wait on each other for good once both are full.
@TLAModel
struct EchoForeverDesk {
    @Linked var bell = EchoBell()
    @Temporal var roomReturns: TemporalProperty { .alwaysEventually(pendingDeliveries.count < 2) }
    private(set) var tocks = false
    @Fair @Action mutating func tick() { tocks = !tocks }
    @Action mutating func poke() throws {
        try $bell.send(.ring)
    }
    @Outputs(of: \Self.$bell)
    private mutating func bellSaid(_ output: EchoBell.Output) throws {
        switch output {
        case .done: try $bell.send(.ring)
        }
    }
}

/// The soundness review's C_Circ: `poke` twice leaves a ring in the bell's inbox and its `done` in the outbox. The
/// handler of the second `done` sends nothing, yet each queue needs room the other holds, and no input is left: the
/// messages wait for good, which the export's `NoStuckMailbox` reports.
@TLAModel
struct StuckEchoDesk {
    @Linked var bell = EchoBell()
    private(set) var echoed = false
    @Action mutating func poke() throws {
        try $bell.send(.ring)
    }
    @Outputs(of: \Self.$bell)
    private mutating func bellSaid(_ output: EchoBell.Output) throws {
        switch output {
        case .done:
            if !echoed {
                try $bell.send(.ring)
                echoed = true
            }
        }
    }
}

/// The holder takes two pokes and reads every answer: every message is taken, and the model ends with empty queues
/// and nothing to do, which is no finding.
@TLAModel
struct QuietEchoDesk {
    @Linked var bell = EchoBell()
    private(set) var pokes = 0
    @Action mutating func poke() throws {
        try #when(pokes < 2)
        pokes += 1
        try $bell.send(.ring)
    }
    @Outputs(of: \Self.$bell)
    private mutating func bellSaid(_ output: EchoBell.Output) {
        switch output {
        case .done: break
        }
    }
}

/// `StuckEchoDesk` with a third poke and a constraint that stops the search after the first: the stuck state lies
/// past the constraint. TLC judges invariants in a state the constraint turns away, so `#check` must too.
@TLAModel
struct ConstrainedEchoDesk {
    @Linked var bell = EchoBell()
    private(set) var echoed = false
    private(set) var pokes = 0
    @Action mutating func poke() throws {
        try #when(pokes < 3)
        pokes += 1
        try $bell.send(.ring)
    }
    @Outputs(of: \Self.$bell)
    private mutating func bellSaid(_ output: EchoBell.Output) throws {
        switch output {
        case .done:
            if !echoed {
                try $bell.send(.ring)
                echoed = true
            }
        }
    }
    @Constraint var fewPokes: Bool { pokes < 2 }
}

/// Two kinds of stop: `block` first leaves a process waiting with every mailbox empty; two pokes leave a message
/// waiting for good.
@TLAModel
struct TwoStopsEchoDesk {
    @Linked var bell = EchoBell()
    private(set) var echoed = false
    private(set) var blocked = false
    private(set) var pokes = 0
    private(set) var never = false
    @Action mutating func block() throws {
        try #when(pokes == 0 && !blocked)
        blocked = true
    }
    @Action mutating func poke() throws {
        try #when(!blocked && pokes < 2)
        pokes += 1
        try $bell.send(.ring)
    }
    @Process private static func waiter() async throws { try await wait() }
    @Step private mutating func wait() throws { try #when(never) }
    @Outputs(of: \Self.$bell)
    private mutating func bellSaid(_ output: EchoBell.Output) throws {
        switch output {
        case .done:
            if !echoed {
                try $bell.send(.ring)
                echoed = true
            }
        }
    }
}

/// `StuckEchoDesk` with a step that changes nothing and can always run: some step is enabled everywhere, so no
/// message is stuck, as the export's ENABLED says.
@TLAModel
struct StutterEchoDesk {
    @Linked var bell = EchoBell()
    private(set) var echoed = false
    private(set) var pokes = 0
    @Action mutating func idle() {}
    @Action mutating func poke() throws {
        try #when(pokes < 2)
        pokes += 1
        try $bell.send(.ring)
    }
    @Outputs(of: \Self.$bell)
    private mutating func bellSaid(_ output: EchoBell.Output) throws {
        switch output {
        case .done:
            if !echoed {
                try $bell.send(.ring)
                echoed = true
            }
        }
    }
}
