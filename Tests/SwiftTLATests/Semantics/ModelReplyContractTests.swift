@testable import CheckFixtures
import SwiftTLA
import Testing

struct ModelReplyContractTests {
    private func dispatch<M: Model>(_ model: inout M, _ input: M.Input) throws(Refusal) -> M.Reply {
        try model.step(input)
    }

    @Test func aDeniedRequestCommitsItsOwnReplyAndState() throws {
        var stock = UnionInventory()
        guard case .reserve(let reserved) = try dispatch(&stock, .reserve) else {
            Issue.record("Expected a reservation reply")
            return
        }
        #expect(reserved)
        #expect(!stock.available)
        #expect(stock.lastOperation == 1)

        guard case .remove(let removed) = try dispatch(&stock, .remove) else {
            Issue.record("Expected a removal reply")
            return
        }
        #expect(!removed)
        #expect(!stock.available)
        #expect(stock.lastOperation == 2)

        guard case .restock(let changed) = try dispatch(&stock, .restock) else {
            Issue.record("Expected a restock reply")
            return
        }
        #expect(changed)
        #expect(stock.available)
        #expect(stock.lastOperation == 3)
    }

    @Test func aRefusedPressPreservesBothCommittedMemberWrites() throws {
        var holder = LampAndCounter()
        _ = try dispatch(&holder, .press)
        _ = try dispatch(&holder, .press)

        #expect(throws: Refusal(reason: "counter.count < 2 does not hold")) { _ = try dispatch(&holder, .press) }
        #expect(holder.lamp.flips == 2)
        #expect(holder.counter.count == 2)
    }
}
