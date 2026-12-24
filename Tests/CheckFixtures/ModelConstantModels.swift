import SwiftTLA
import SwiftTLAMacros

/// Every place a stock room can name its own constants: a starting value, an action and a claim.
@TLAModel
public struct StockRoom {
    public enum Item: CaseIterable, Hashable, Sendable { case reuben, blt }
    static let delivery = 3
    private static let vans = 1

    public private(set) var onHand: TotalMap<Item, Int> = TotalMap(repeating: Self.delivery)
    public private(set) var onOrder = StockRoom.vans - 1
    public private(set) var open = Self.delivery > 0

    @Action public mutating func sell(_ item: Item) throws {
        try #when(open && onHand[item] > 0)
        onHand[item] -= 1
    }

    @Action public mutating func restock(_ item: Item) throws {
        try #when(onHand[item] < StockRoom.delivery)
        onHand[item] = Self.delivery
    }

    @Invariant var neverOverfull: Bool { onHand.values.allSatisfy { $0 <= StockRoom.delivery } }
}
