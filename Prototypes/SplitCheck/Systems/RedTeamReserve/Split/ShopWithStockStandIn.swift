// Written by hand by the DESIGN.md rules from Shop and Buyer in Reserve.swift, with Stock replaced by StockStandIn.
import SwiftTLA
import SwiftTLAMacros

@Fair @TLAModel
struct BuyerWithStockStandIn {
    @Linked var stock: StockStandIn
    private(set) var first = false
    private(set) var second = false
    private(set) var answered = false

    @Process private mutating func buy() async throws {
        first = try await stock.reserve()
        second = try await stock.reserve()
        answered = true
    }

    @Invariant var notBoth: Bool { !(first && second) }
}

@TLAModel
struct ShopWithStockStandIn {
    @Linked(capacity: 2) var stock = StockStandIn()
    @Owned private(set) var buyer = BuyerWithStockStandIn(stock: \Self.$stock)
}
