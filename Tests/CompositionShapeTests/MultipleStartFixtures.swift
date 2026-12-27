import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StartingBell {
    @Outputs enum Output: Hashable, Sendable { case rang }
    private(set) var rung = 0

    @Action mutating func ring() {
        rung = (rung + 1) % 3
        outputs.rang()
    }
}

@TLAModel
struct StartingDesk {
    @Linked var bell = StartingBell()
    private(set) var heard: Int = #anyOf(0...2)
    private(set) var sent: Int = #anyOf(0...1)

    @Action mutating func press() throws {
        try #when(sent == 0)
        try $bell.send(.ring)
        sent = 1
    }

    @Outputs(of: \Self.$bell)
    private mutating func bellSaid(_ output: StartingBell.Output) {
        switch output {
        case .rang: heard = (heard + 1) % 3
        }
    }
}

@TLAModel
struct StartingLimit {
    let end: Int
    private(set) var value: Int = #anyOf(0...1)
    @Action mutating func advance() throws {
        try #when(value < end)
        value += 1
    }
}
