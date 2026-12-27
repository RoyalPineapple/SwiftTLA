@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

struct ComposedSwapsTests {
    @Test("The composer keeps one concrete state per family, including the claim's fixed fillings")
    func families() throws {
        typealias Machine = SwapFavouringTill.Machine
        let initial = try Machine.initialMachines(configuration: .init(menu: Set(SwapFavouringTill.Filling.allCases)))
        let first = try #require(initial.first)
        let side = try #require(try CompositionSide.single(initial, checkDeadlock: false))
        let safety = Set(Machine.invariantProperties)
        let facts = try first._valueSymmetryFacts()
        let plan = try #require(ValueSymmetryPlan(facts, checking: safety, safety: safety))
        let search = try #require(plan.searches.first)
        let reduced = try side.swapping(search) { Machine.claimSwiftNames[$0] ?? String(describing: $0) }
        let (run, ambiguous) = try ChoiceAmbiguity.watching { try ComposedCheck(reduced, budget: 100) }
        #expect(!ambiguous)
        #expect(run.verdict == "holds")
        // The three possible fillings give 1 + 3 + 9 orders. With two interchangeable fillings the
        // pairs are BLT/BLT, BLT/other, other/BLT, two alike or two different.
        let full = try ComposedCheck(side, budget: 100)
        #expect(full.stored.count == 13)
        #expect(run.stored.count == 8)
        var graph = try side.checking([])
        #expect(graph.invariants.isEmpty)
        let broken = try graph.broken(at: side.starts[0], atLevel: 1)
        #expect(broken.isEmpty)
    }

    @Test("A named filling stays put in its own search and the concrete witness survives")
    func separateClaims() throws {
        let report = try checkReport(named: "SwapTill", claims: ["rightSandwich", "bothReady"],
                                             failing: [], fairness: nil, maximumStates: 10_000) {
            try SwapTill.Machine.initialMachines(configuration: .init(menu: [.blt, .grilledCheese, .reuben, .hotDog]))
        }
        let searches = try #require(report.swappedSearches)
        #expect(searches.count == 2)
        let named = try #require(searches.first { $0.claims == ["bothReady"] })
        #expect(Set(named.fixed) == ["blt", "grilledCheese"])
        #expect(Set(named.swapped) == ["reuben", "hotDog"])
        #expect(report.claims == ["rightSandwich": .held, "bothReady": .reached])
        let witness = try #require(report.witnesses["bothReady"])
        #expect(witness.steps.count > 1)
    }

    @Test("A temporal claim keeps the whole check concrete")
    func temporalClaim() throws {
        let report = try checkReport(named: "SwapShortRackTill", claims: ["windowClears"],
                                             failing: ["rackNeverEmpty"], fairness: nil, maximumStates: 1_000) {
            try SwapShortRackTill.Machine.initialMachines(configuration: .init(menu: [.blt, .grilledCheese]))
        }
        #expect(report.outcome == .violated("rackNeverEmpty"))
        #expect(report.swappedSearches == nil)
        #expect(report.swapsUnavailable == nil)
    }

    @Test("An ambiguous choice retries the whole model and reports why")
    func ambiguousChoice() throws {
        let report = try checkReport(named: "SwapGrabbingTill", claims: [], failing: [], fairness: nil,
                                             maximumStates: 1_000) {
            try SwapGrabbingTill.Machine.initialMachines(configuration: .init(menu: [.blt, .grilledCheese]))
        }
        #expect(report.outcome == .held)
        #expect(report.swappedSearches == nil)
        #expect(report.swapsUnavailable?.contains("order of the values") == true)
        #expect(report.distinctStates != nil)
    }
}
