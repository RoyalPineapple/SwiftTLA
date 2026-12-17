import SwiftTLA
import SwiftTLAMacros

/// Fields written through type aliases, an initial domain and a preferred start.
@TLAModel
struct SeatPrices {
    typealias Prices = [Int: Int]
    typealias Seats = Set<Int>

    var prices: Prices = [1: 10, 2: 20]
    var sold: Seats = []
    var offer: Int = oneOf(1...2)

    static var initial: State { .init(prices: [1: 10, 2: 20], sold: [], offer: 2) }

    @Action("reprice") mutating func reprice() { prices[1] = offer }

    @Action("sell") mutating func sell(@In(1...2) seat: Int) {
        require(!sold.contains(seat))
        sold.insert(seat)
    }

    @Invariant("twoSeats") var twoSeats: Bool { sold.count <= 2 }
}
