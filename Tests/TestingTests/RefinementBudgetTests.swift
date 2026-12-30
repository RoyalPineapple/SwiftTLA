@testable import CheckFixtures
import Foundation
@testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

struct RefinementBudgetTests {
    @Test("Refinement spends the check's state limit, and a member that runs out stays concrete and says why")
    func refinementSpendsTheLimit() throws {
        typealias Machine = _CheckedSubject<ChainOwner>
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
        // A refinement that runs out is charged all that was left, and no more.
        #expect(role.refinementStates == measured.refinementStates - 1)
        #expect(plan.discoveryStates + plan.refinementStates == covering - 1)
    }

    @Test("Members that share one discovery pay for it once and split what it leaves, in the order they run")
    func sharedDiscoveryIsChargedOnce() throws {
        typealias Machine = _CheckedSubject<SharedChainOwner>
        let starts = try Machine.initialMachines()
        let root = try #require(starts.first)
        let nodes = try root.topology(starts.map(\.snapshot), selection: [], prefix: "")
        let measured = try LinkedSearch(nodes)
        #expect(measured.roles.map(\.name) == ["advanced", "watched"])
        #expect(measured.analyses == 1 && measured.refinementStates > 0)
        let covering = measured.discoveryStates + measured.refinementStates
        let exact = try LinkedSearch(nodes, limit: covering)
        #expect(exact.roles.allSatisfy { $0.fallback != "state limit reached during refinement" }, "\(exact.roles)")
        #expect(exact.refinementStates == measured.refinementStates)

        let short = try LinkedSearch(nodes, limit: covering - 1)
        #expect(short.roles.map(\.fallback) == [measured.roles[0].fallback, "state limit reached during refinement"],
                "\(short.roles)")
        #expect(short.discoveryStates + short.refinementStates == covering - 1)
    }

    @Test("A first member that needs more than is left uses it up, so a later member that would fit on its own stays concrete")
    func laterMemberGetsNothing() throws {
        let nodes = try sharedChainNodes()
        let measured = try LinkedSearch(nodes)
        let advanced = try #require(measured.roles.first?.refinementStates)
        let watched = try #require(measured.roles.last?.refinementStates)
        #expect(watched < advanced)
        let limit = measured.discoveryStates + watched
        let plan = try LinkedSearch(nodes, limit: limit)
        let limitReason = "state limit reached during refinement"
        #expect(plan.roles.map(\.fallback) == [limitReason, limitReason], "\(plan.roles)")
        #expect(plan.roles.map(\.refinementStates) == [watched, 0])
        #expect(plan.discoveryStates + plan.refinementStates == limit)
        #expect(!plan.reduced)
    }

    @Test("One worker and several workers give the same roles, reasons and refinement counts", arguments: [0, -1, 1])
    func workersAgree(offset: Int) throws {
        let nodes = try sharedChainNodes()
        let measured = try LinkedSearch(nodes)
        let limit = measured.discoveryStates + measured.refinementStates + offset
        func summary(_ plan: LinkedSearch) -> [String] {
            plan.roles.map { "\($0.name) \($0.fallback ?? "reduced") \($0.classes) \($0.refinementStates ?? -1)" }
        }
        let one = try LinkedSearch(nodes, limit: limit, workers: 1)
        let several = try LinkedSearch(nodes, limit: limit, workers: 4)
        #expect(summary(one) == summary(several))
        #expect(one.discoveryStates + one.refinementStates == several.discoveryStates + several.refinementStates)
    }

    @Test("A member whose refinement fails after examining more than is left uses up the rest, like a member that runs out")
    func failedRefinementIsCharged() {
        typealias Analysis = LinkedSearch.Analysis
        func member(refined: Int, fallback: String?) -> Analysis {
            var result = Analysis(fallback: fallback ?? "")
            result.fallback = fallback
            result.partitioned = fallback == nil
            result.refined = refined
            return result
        }
        // A fits, B fails validation after examining more than A left, and C would fit on its own.
        var results = [member(refined: 10, fallback: nil), member(refined: 50, fallback: "invalid"), member(refined: 1, fallback: nil)]
        let ranOut = Analysis.chargeInOrder(&results, [0, 1, 2], left: 55)
        let limitReason = "state limit reached during refinement"
        #expect(ranOut == [1, 2])
        #expect(results.map(\.fallback) == [nil, limitReason, limitReason])
        #expect(results.map(\.refined) == [10, 45, 0])

        // B's failure fits in what A left: B keeps its own reason and is charged, and C gets the rest.
        results = [member(refined: 10, fallback: nil), member(refined: 40, fallback: "invalid"), member(refined: 1, fallback: nil)]
        #expect(Analysis.chargeInOrder(&results, [0, 1, 2], left: 55).isEmpty)
        #expect(results.map(\.fallback) == [nil, "invalid", nil])
    }

    @Test("A refinement that examines every row and then cannot bind is charged the rows, through the real preparation")
    func failedRefinementIsChargedThroughPreparation() throws {
        typealias Machine = _CheckedSubject<ChainOwner>
        typealias Analysis = LinkedSearch.Analysis
        let starts = try Machine.initialMachines()
        let root = try #require(starts.first)
        let nodes = try root.topology(starts.map(\.snapshot), selection: [], prefix: "")
        let measured = try LinkedSearch(nodes)
        let node = try #require(nodes.first { $0.route != nil })
        guard case .complete(let material) = try Analysis.discover([node], children: LinkedSearch(),
                                                                   limit: defaultCheckStateLimit) else {
            Issue.record("Discovery did not complete")
            return
        }
        // Two keys for the same state cannot be bound, and binding comes after the partition examined every row.
        var keys = material.keys
        try #require(keys.count > 1)
        keys[1] = keys[0]
        let broken = LinkedMaterial(graph: material.graph, keys: keys)
        let covering = measured.discoveryStates + measured.refinementStates
        let failed = try Analysis.prepare([node], children: LinkedSearch(), limit: covering, storage: nil, captured: broken)[0]
        #expect(failed.table == nil && !failed.ranOut)
        #expect(failed.refined == measured.refinementStates)
        let short = try Analysis.prepare([node], children: LinkedSearch(), limit: covering - 1, storage: nil, captured: broken)[0]
        #expect(short.ranOut && short.refined == measured.refinementStates - 1)
        #expect(short.fallback == "state limit reached during refinement")
    }

    private func sharedChainNodes() throws -> [LinkedNode] {
        typealias Machine = _CheckedSubject<SharedChainOwner>
        let starts = try Machine.initialMachines()
        let root = try #require(starts.first)
        return try root.topology(starts.map(\.snapshot), selection: [], prefix: "")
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
