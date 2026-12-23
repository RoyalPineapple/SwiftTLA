import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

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

@Suite("A model reads its own constants")
struct ModelConstantTests {
    @Test("a field starts at a constant named through `Self` or the model")
    func startingValues() throws {
        let machine = try StockRoom.Machine.makeMachine()
        #expect(machine.state.onHand == TotalMap<StockRoom.Item, Int>(repeating: 3))
        #expect(machine.state.onOrder == 0)
        #expect(machine.state.open)
    }

    @Test("the checker visits every stock level from none to a full delivery")
    func stockLevels() async throws {
        let report = try await #check(StockRoom.self)
        #expect(report.outcome == .held)
        // Each item holds 0 to 3, so there are 16 stock levels. The model treats the two items alike, so the check
        // swaps them and keeps one state for each pair of levels that swapping turns into each other: 4 levels
        // where both items match and 6 where they differ.
        #expect(report.swappedSearches?.count == 1)
        let search = try #require(report.swappedSearches?.first)
        #expect(Set(search.swapped) == ["blt", "reuben"])
        #expect(search.states == 10)
        #expect(report.distinctStates == nil)
    }
}
