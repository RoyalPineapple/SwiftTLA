import SwiftTLA
import SwiftTLAMacros

/// Each action has one outcome at most. The hidden gate keeps both steps on the ordinary step body.
@TLAModel
struct UpdateTypeTurnstile {
    private(set) var passes = 0
    private(set) var fare = 3
    @Control private(set) var gate = 0

    @TLAName("Pay") @Action mutating func pay() throws {
        try require(gate == 0 && passes < 2)
        gate = 1
    }

    @TLAName("Pass") @Action mutating func pass() throws {
        try require(gate == 1)
        gate = 0
        passes += 1
    }
}

/// `restock` has one outcome. `serve` has one outcome for each amount it can choose.
@TLAModel
struct UpdateTypeDispenser {
    private(set) var stock = 2
    private(set) var served = 0
    private(set) var serial = 40

    @TLAName("Restock") @Action mutating func restock() throws {
        try require(stock == 0)
        stock = 2
    }

    @TLAName("Serve") @Action mutating func serve() throws {
        let amount = try oneOf(1...2)
        try require(amount <= stock)
        stock -= amount
        served = amount
    }
}
