import Foundation
@testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

struct RefinementBudgetTests {
    @Test("Refinement spends the check's state limit, and a member that runs out stays concrete and says why")
    func refinementSpendsTheLimit() throws {
        typealias Machine = ChainOwner.Machine
        let starts = try Machine.initialMachines()
        let root = try #require(starts.first)
        let nodes = try root.topology(starts.map(\.snapshot), selection: [], prefix: "")
        let plan = try LinkedSearch(nodes, limit: 3_000)
        #expect(plan.discoveryStates == 301)
        #expect(!plan.reduced)
        let role = try #require(plan.roles.first)
        #expect(role.fallback == "state limit reached during refinement")
        #expect(role.reduction == nil)
    }
}
