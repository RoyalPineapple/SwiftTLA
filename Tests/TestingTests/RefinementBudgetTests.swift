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
        let measured = try LinkedSearch(nodes)
        #expect(measured.discoveryStates == 301 && measured.refinementStates > 0)
        let covering = measured.discoveryStates + measured.refinementStates
        let finished = try #require(try LinkedSearch(nodes, limit: covering).roles.first)
        #expect(finished.fallback == "no equivalent states")

        let plan = try LinkedSearch(nodes, limit: covering - 1)
        #expect(plan.discoveryStates == 301)
        #expect(!plan.reduced)
        let role = try #require(plan.roles.first)
        #expect(role.fallback == "state limit reached during refinement")
        #expect(role.reduction == nil)
    }

    @Test("A stop found on linked classes is replayed on the concrete model before it is reported")
    func stopIsReplayed() async throws {
        var stopped: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            stopped = try await #check(StuckAskingOwner.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("StuckAskingOwner stopped:") }
        }
        let report = try #require(stopped)
        #expect(report.outcome == .stopped)
        #expect(report.exploredKeys != nil)
        #expect(report.replayedLinkedWitnesses == true)
    }
}
