import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct HostWithBeeperStandIn {
    @Linked var beeper = BeeperStandIn()
    private(set) var called = false
    private(set) var heard = false

    @Action mutating func call() throws {
        try #when(!called)
        called = true
        try $beeper.send(.ping)
    }

    @Outputs(of: \Self.$beeper)
    private mutating func beeperSaid(_ output: BeeperStandIn.Output) {
        switch output {
        case .hi: heard = true
        }
    }

    @Invariant var heardOnlyAfterCall: Bool { !heard || called }
}
