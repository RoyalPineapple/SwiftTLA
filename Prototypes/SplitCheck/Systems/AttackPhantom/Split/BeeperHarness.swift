// By DESIGN.md's rules (R5, R6, R9): the real beeper linked with the wall's capacity, any sender.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BeeperHarness {
    @Linked(capacity: 1) var beeper = Beeper()

    @Action mutating func sendPing() throws {
        try $beeper.send(.ping)
    }

    @Action mutating func afterRefusal() throws {
        try #when(true)
    }

    @Outputs(of: \Self.$beeper)
    private mutating func beeperSaid(_ output: Beeper.Output) throws {
        switch output {
        case .hi: try #when(true)
        }
    }
}
