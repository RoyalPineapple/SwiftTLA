import SwiftTLA
import SwiftTLAMacros

/// Each action has one outcome at most. The hidden gate keeps both steps on the ordinary step body.
@TLAModel
struct UpdateTypeTurnstile {
    var passes = 0
    var fare = 3
    @Control var gate = 0

    @Action("Pay") mutating func pay() {
        require(gate == 0 && passes < 2)
        gate = 1
    }

    @Action("Pass") mutating func pass() {
        require(gate == 1)
        gate = 0
        passes += 1
    }
}

/// `restock` has one outcome. `serve` has one outcome for each amount it can choose.
@TLAModel
struct UpdateTypeDispenser {
    var stock = 2
    var served = 0
    var serial = 40

    @Action("Restock") mutating func restock() {
        require(stock == 0)
        stock = 2
    }

    @Action("Serve") mutating func serve() {
        let amount = oneOf(1...2)
        require(amount <= stock)
        stock -= amount
        served = amount
    }
}
