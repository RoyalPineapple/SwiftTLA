@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct ComposedSwapsTests {
    @Test("Watching for ambiguous choices visits each candidate once")
    func choiceOrder() {
        var seen: [Int] = []
        let matches = Locked(false)
        let minimum = _choose(from: [2, 4, 3, 1], where: { seen.append($0); return $0 != 3 },
                              choices: ChoiceScript(multipleMatches: matches))
        #expect(minimum == 1 && matches.withLock { $0 })
        #expect(seen == [2, 4, 3, 1])
        seen.removeAll()
        let other = Locked(false)
        let only = _choose(from: [[2], [4], [3], [1]], where: { seen.append($0[0]); return $0 == [3] },
                           choices: ChoiceScript(multipleMatches: other))
        #expect(only == [3] && !other.withLock { $0 })
        #expect(seen == [2, 4, 3, 1])
    }

    @Test("The checker keeps one concrete state per family, including the claim's fixed fillings")
    func families() throws {
        typealias Machine = SwapFavouringTill
        let initial = try Machine.initialMachines(configuration: .init(menu: Set(SwapFavouringTill.Filling.allCases)))
        let first = try #require(initial.first)
        let safety = Set(Machine.invariantProperties)
        let facts = try first._valueSymmetryFacts()
        let plan = try #require(ValueSymmetryPlan(facts, checking: safety, safety: safety))
        let search = try #require(plan.searches.first)
        let request = CheckRequest<Machine>("SwapFavouringTill", checking: safety, deadlock: nil, starts: { _ in initial })
        let report = try request.checkReport(initial: initial, maximumStates: 100, swapping: search.group)
        guard case .exhausted(let reduced) = report.outcome else { Issue.record("Expected complete quotient"); return }
        #expect(report.coverage.propertyResults[.noReuben]?.observed == .satisfied)
        // The three possible fillings give 1 + 3 + 9 orders. With two interchangeable fillings the
        // pairs are BLT/BLT, BLT/other, other/BLT, two alike or two different.
        let full = try ReachabilityGraph(initialMachines: initial, maximumStates: 100,
                                         checking: ModelChecks(properties: safety, checkDeadlock: false))
        #expect(full.safetyViolations.isEmpty)
        #expect(full.stateCount == 13)
        #expect(reduced.stateCount == 8)
        let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: 100,
                                          checking: ModelChecks(properties: [], checkDeadlock: false))
        #expect(graph.checking.properties.isEmpty)
        #expect(graph.initialStates == [first.snapshot])
        #expect(graph.safetyViolations.isEmpty)
    }

    @Test("A named filling stays put in its own search and the concrete witness survives")
    func separateClaims() throws {
        let report = try checkReport(named: "SwapTill", claims: ["rightSandwich", "bothReady"],
                                             failing: [], fairness: nil, maximumStates: 10_000) {
            try SwapTill.initialMachines(configuration: .init(menu: [.blt, .grilledCheese, .reuben, .hotDog]))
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
            try SwapShortRackTill.initialMachines(configuration: .init(menu: [.blt, .grilledCheese]))
        }
        #expect(report.outcome == .violated("rackNeverEmpty"))
        #expect(report.swappedSearches == nil)
        #expect(report.swapsUnavailable == nil)
    }

    @Test("A reached #choose counts even if the attempt refuses, while #oneOf still visits the whole menu")
    func refusedAfterChoosing() throws {
        for inspect in [false, true] {
            let report = try checkReport(named: "SwapRefusingTill", claims: [], failing: [], fairness: nil,
                                         maximumStates: 10) {
                try SwapRefusingTill.initialMachines(configuration: .init(menu: [.blt, .reuben], inspect: inspect))
            }
            #expect(report.outcome == .held)
            if inspect {
                #expect(report.swappedSearches == nil)
                #expect(report.swapsUnavailable?.contains("order of the values") == true)
                #expect(report.distinctStates == 3)
            } else {
                #expect(report.swappedSearches?.map(\.states) == [2])
                #expect(report.swapsUnavailable == nil)
            }
        }
    }

    @Test("An ambiguous choice retries the whole model and reports why")
    func ambiguousChoice() throws {
        let report = try checkReport(named: "SwapGrabbingTill", claims: [], failing: [], fairness: nil,
                                             maximumStates: 1_000) {
            try SwapGrabbingTill.initialMachines(configuration: .init(menu: [.blt, .grilledCheese]))
        }
        #expect(report.outcome == .held)
        #expect(report.swappedSearches == nil)
        #expect(report.swapsUnavailable?.contains("order of the values") == true)
        #expect(report.distinctStates != nil)
    }
}

extension ComposedSwapsTests {
    @Test("An owned shelf keeps the case distinguished by its holder's invariant")
    func ownedShelf() async throws {
        let report = try await #check(SwapCounter.self, claims: \.bltOnShelf)
        #expect(report.outcome == .held)
        #expect(report.claims == ["bltOnShelf": .held])
        let searches = try #require(report.swappedSearches)
        #expect(searches.count == 1)
        let search = try #require(searches.first)
        #expect(search.fixed == ["blt"])
        #expect(Set(search.swapped) == ["grilledCheese", "reuben"])
        // Empty shelf, a BLT and one representative of the other two sandwiches.
        #expect(search.states == 3)
        let full = try ReachabilityGraph(initialMachines: _CheckedSubject<SwapCounter>.initialMachines(),
                                         maximumStates: 10,
                                         checking: ModelChecks(properties: [], checkDeadlock: false))
        #expect(full.stateCount == 4)
    }
}
