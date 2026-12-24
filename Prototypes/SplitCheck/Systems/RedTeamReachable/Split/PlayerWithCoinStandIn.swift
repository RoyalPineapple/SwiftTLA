// Written by hand by the DESIGN.md rules from Player in Reachable.swift, with Coin replaced by CoinStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PlayerWithCoinStandIn {
    @Linked var coin = CoinStandIn()
    private(set) var tossed = false
    private(set) var sawHeads = false

    @Action mutating func toss() throws {
        try #when(!tossed)
        tossed = true
        try $coin.send(.flip)
    }

    @Outputs(of: \Self.$coin)
    private mutating func coinSaid(_ output: CoinStandIn.Output) {
        switch output {
        case .heads: sawHeads = true
        case .tails: break
        }
    }

    @Reachable var headsCanShow: Bool { sawHeads }
}
