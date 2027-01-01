import SwiftTLA
import SwiftTLAMacros

/// In TLA+ an action is a relation: `toss` has two next states.
@TLAModel
struct CoinToss {
    private(set) var side = 0

    @Action mutating func toss() throws {
        let landed = try #oneOf([1, 2])
        side = landed
    }

    @Action mutating func rest() throws {
        try #when(side == 0, "The coin has not landed")
    }
}
