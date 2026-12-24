// Written by hand by the DESIGN.md rules from Ringer in Outbox.swift, with Bell replaced by BellStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RingerWithBellStandIn {
    @Linked var bell = BellStandIn()
    private(set) var pressed = 0
    private(set) var heard = 0

    @Action mutating func press() throws {
        try #when(pressed < 2)
        pressed += 1
        try $bell.send(.press)
    }

    @Outputs(of: \Self.$bell)
    private mutating func bellSaid(_ output: BellStandIn.Output) {
        switch output {
        case .rang: heard += 1
        case .ready: heard += 1
        }
    }
}
