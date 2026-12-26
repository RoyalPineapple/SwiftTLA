@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import ModelRunSupport
import Testing

@Suite("A model reads its own constants")
struct ModelConstantTests {
    @Test("a field starts at a constant named through `Self` or the model")
    func startingValues() throws {
        let machine = ModelRun(StockRoom())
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
