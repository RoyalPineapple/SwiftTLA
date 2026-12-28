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
