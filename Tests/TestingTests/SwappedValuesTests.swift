@testable import CheckFixtures
import SwiftTLA
@testable import SwiftTLATesting
import Testing

/// A check swaps values the compiler proved the model treats alike, and visits one state of each swapped family.
@Suite("A check swaps the values a model treats alike")
struct SwappedValuesTests {
    @Test("a deli's fillings are swapped for its invariants, and every claim gets the same verdict as without swaps")
    func swapsTheFillings() async throws {
        let report = try await #check(SwapTill.self, configuration: .init(menu: [.blt, .grilledCheese, .reuben]),
                                      claims: \.rightSandwich, \.allBusy)
        #expect(report.outcome == .held)
        #expect(report.claims == ["rightSandwich": .held, "allBusy": .reached])
        let search = try #require(report.swappedSearches?.only)
        #expect(Set(search.swapped) == ["blt", "grilledCheese", "reuben"])
        #expect(search.fixed.isEmpty)
        // Counted independently: every state of the search without swaps, grouped by the states the six swaps of the
        // three fillings make of it.
        #expect(search.states == (try Self.families(menu: [.blt, .grilledCheese, .reuben])))
        #expect(report.distinctStates == nil)
        #expect(report.description.contains("Swapping blt, grilledCheese, reuben:"))
    }

    @Test("a claim that names fillings keeps them in place, in a search of its own")
    func aClaimKeepsWhatItNames() async throws {
        let report = try await #check(SwapTill.self, configuration: .init(menu: [.blt, .grilledCheese, .reuben, .hotDog]),
                                      claims: \.rightSandwich, \.bothReady)
        #expect(report.claims == ["rightSandwich": .held, "bothReady": .reached])
        let searches = try #require(report.swappedSearches)
        #expect(searches.count == 2)
        let named = try #require(searches.first { $0.claims == ["bothReady"] })
        #expect(Set(named.fixed) == ["blt", "grilledCheese"])
        #expect(Set(named.swapped) == ["reuben", "hotDog"])
        #expect(report.distinctStates == nil)
        let witness = try #require(report.witnesses["bothReady"])
        #expect(witness.steps.count > 1)
    }

    @Test("a claim that leaves nothing to swap puts every claim in one search without swaps")
    func nothingLeftToSwap() async throws {
        let report = try await #check(SwapTill.self, configuration: .init(menu: [.blt, .grilledCheese, .reuben]),
                                      claims: \.rightSandwich, \.bothReady)
        #expect(report.claims == ["rightSandwich": .held, "bothReady": .reached])
        // Only reuben is left to swap for bothReady, which is no swap at all. A search without swaps has to run, so it
        // checks rightSandwich too, and the check does no more work than it would without swaps.
        #expect(report.swappedSearches == nil)
        #expect(report.distinctStates == (try Self.states(menu: [.blt, .grilledCheese, .reuben])))
    }

    @Test("a claim over whole runs puts every claim in one search without swaps")
    func temporalBeside() async throws {
        let report = try await #check(SwapTill.self, configuration: .init(menu: [.blt, .grilledCheese]),
                                      claims: \.rightSandwich, failing: \.windowClears)
        // The kitchen may keep cooking while customers keep ordering, so the window need never clear.
        #expect(report.outcome == .violated("windowClears"))
        #expect(report.claims == ["rightSandwich": .held, "windowClears": .violated])
        #expect(report.trace?.cycleStart != nil)
        #expect(report.swappedSearches == nil)
        #expect(report.distinctStates == (try Self.states(menu: [.blt, .grilledCheese])))
    }

    @Test("a check with a claim over whole runs stops at the first violation, and searches once")
    func stopsAtTheFirstViolation() async throws {
        var checked: SwiftTLATesting.CheckReport?
        // windowClears is left undecided by the stop, so the check records that as an issue.
        try await withKnownIssue {
            checked = try await #check(SwapShortRackTill.self, configuration: .init(menu: [.blt, .grilledCheese]),
                                       claims: \.windowClears, failing: \.rackNeverEmpty)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("Not decided, and not named in `failing:`: windowClears.") }
        }
        let report = try #require(checked)
        #expect(report.outcome == .violated("rackNeverEmpty"))
        // Three orders empty the rack. Before, a search with swaps found that, and then a second search without swaps
        // for windowClears visited every state of the till.
        #expect(report.swappedSearches == nil)
        let states = try #require(report.distinctStates)
        #expect(states < 20)
    }

    @Test("a violation in a later search with swaps stops that search")
    func stopsInALaterSearch() async throws {
        let report = try await #check(SwapShortRackTill.self, configuration: .init(menu: [.blt, .grilledCheese, .reuben]),
                                      claims: \.ticketsFit, \.windowFits, failing: \.noBLTCooked)
        #expect(report.outcome == .violated("noBLTCooked"))
        #expect(report.claims == ["ticketsFit": .held, "windowFits": .held, "noBLTCooked": .violated])
        let searches = try #require(report.swappedSearches)
        #expect(searches.map(\.claims) == [["ticketsFit", "windowFits"], ["noBLTCooked"]])
        // Order a BLT, cook it: the second search stops two steps in, well before it has seen every state.
        let second = try #require(searches.last?.states)
        #expect(second < 20)
        #expect(second < (try #require(searches.first?.states)))
    }

    @Test("The deciding search supplies both its verdict and its own trace")
    func mergingResults() {
        typealias Report = SwiftTLATesting.CheckReport
        func search(_ outcome: Report.Outcome, _ id: String) -> Report {
            let start = Report.Step(action: nil, arguments: [:], state: ["search": id])
            let path = Report.Trace(steps: [start], cycleStart: nil, alwaysPossible: [], repeatedlyPossible: [])
            return Report(model: "Till", outcome: outcome, claims: [:], claimsLeftOut: [],
                          constraintsApplied: [], fairnessAssumed: nil, maximumStates: 4, distinctStates: 1,
                          transitions: 0, depth: 0, trace: path, witnesses: [:])
        }
        let missing = search(.undetermined("z"), "unresolved")
        let limited = search(.stateLimitReached, "limited")
        let stopped = search(.stopped, "stopped")
        let failure = search(.violated("a"), "counterexample")
        for prior in [missing, limited, stopped] {
            let (outcome, trace) = Report.verdict([("b", .undetermined)], deadlock: .notSelected,
                stateLimit: false, prior: prior) { _ in
                Issue.record("A later undecided search cannot supply the earlier trace")
                return nil
            }
            #expect(outcome == prior.outcome)
            #expect(trace == prior.trace)
        }
        let (limit, limitTrace) = Report.verdict([], deadlock: .notSelected, stateLimit: true,
            prior: missing) { _ in limited.trace }
        #expect(limit == limited.outcome)
        #expect(limitTrace == limited.trace)
        let (stop, stopTrace) = Report.verdict([], deadlock: .present, stateLimit: true, prior: limited) { _ in stopped.trace }
        #expect(stop == stopped.outcome)
        #expect(stopTrace == stopped.trace)
        let (winner, witness) = Report.verdict([("a", .violated)], deadlock: .notSelected, stateLimit: false,
            prior: stopped) { _ in failure.trace }
        #expect(winner == failure.outcome)
        #expect(witness == failure.trace)
    }

    @Test("An earlier violation keeps the next swap group unvisited")
    func stopsBeforeLaterGroup() async throws {
        var checked: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            checked = try await #check(SwapShortRackTill.self, configuration: .init(menu: [.blt, .grilledCheese, .reuben]),
                claims: \.ticketsFit, \.noBLTCooked, failing: \.rackNeverEmpty)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("Not decided, and not named in `failing:`: noBLTCooked, ticketsFit.") }
        }
        let report = try #require(checked)
        #expect(report.outcome == .violated("rackNeverEmpty"))
        #expect(report.claims == ["rackNeverEmpty": .violated, "ticketsFit": .undetermined, "noBLTCooked": .undetermined])
        #expect(report.swappedSearches?.map(\.claims) == [["rackNeverEmpty", "ticketsFit"]])
        #expect(report.trace?.steps.count == 4)
    }

    @Test("a filling the model's code names stays in place")
    func namedFillingStays() async throws {
        let report = try await #check(SwapFavouringTill.self, configuration: .init(menu: Set(SwapFavouringTill.Filling.allCases)))
        #expect(report.outcome == .held)
        let search = try #require(report.swappedSearches?.only)
        #expect(Set(search.fixed) == ["reuben", "blt"])
        #expect(Set(search.swapped) == ["grilledCheese", "hotDog"])
    }

    @Test("a #choose with two values to pick from makes the check search without swaps")
    func ambiguousChoice() async throws {
        let report = try await #check(SwapGrabbingTill.self, configuration: .init(menu: [.blt, .grilledCheese]))
        #expect(report.outcome == .held)
        #expect(report.swappedSearches == nil)
        #expect(report.swapsUnavailable != nil)
        #expect(report.distinctStates != nil)
    }

    @Test("a #choose of the least member finds the violation that a swap of the members would hide")
    func leastMemberIsNotSwapped() async throws {
        let report = try await #check(SwapLeastMemberTill.self, failing: \.ownerPicked)
        #expect(report.outcome == .violated("ownerPicked"))
        #expect(report.swappedSearches == nil)
    }

    @Test("a #choose of the least map finds the violation that a swap of its keys would hide")
    func leastMapIsNotSwapped() async throws {
        let report = try await #check(SwapLeastMapTill.self, failing: \.ownerLeftOut)
        #expect(report.outcome == .violated("ownerLeftOut"))
        #expect(report.swappedSearches == nil)
    }

    @Test("free text could spell a filling, so nothing is swapped")
    func freeText() async throws {
        let report = try await #check(SwapNotingTill.self, configuration: .init(menu: [.blt, .grilledCheese]))
        #expect(report.outcome == .held)
        #expect(report.swappedSearches == nil)
        #expect(report.swapsUnavailable == nil)
    }

    /// Every state of the till without swaps, by its formal value.
    private static func projections(menu: Set<SwapTill.Filling>) throws -> [[TLAValue]] {
        let initial = try SwapTill.initialMachines(configuration: .init(menu: menu))
        let machine = try #require(initial.first)
        var states: [[TLAValue]] = []
        _ = try CheckerRun.run(initialMachines: initial, maximumStates: 1_000_000,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false,
            identity: { $0.snapshot }) { event in
            if case .state(_, let snapshot, _, _, _) = event {
                states.append(try machine.formalProjection(of: snapshot).entries.map(\.value))
            }
        }
        return states
    }

    private static func states(menu: Set<SwapTill.Filling>) throws -> Int { try projections(menu: menu).count }

    /// The number of families of states: two states are in one family when renaming the fillings turns one into the
    /// other. Each family is the set of its renamings, written here without the checker's own code.
    private static func families(menu: Set<SwapTill.Filling>) throws -> Int {
        let names = menu.map(\.rawValue).sorted()
        func orders(_ values: [String]) -> [[String]] {
            values.isEmpty ? [[]] : values.indices.flatMap { index in
                var rest = values
                let first = rest.remove(at: index)
                return orders(rest).map { [first] + $0 }
            }
        }
        let renamings = orders(names).map { Dictionary(uniqueKeysWithValues: zip(names, $0)) }
        func rename(_ value: TLAValue, _ map: [String: String]) -> TLAValue {
            switch value {
            case .string(let text): .string(map[text] ?? text)
            case .constant(let text): .constant(map[text] ?? text)
            case .int, .bool: value
            case .set(let elements): .set(Set(elements.map { rename($0, map) }))
            case .tuple(let elements): .tuple(elements.map { rename($0, map) })
            case .record(let record): .record(TLARecord(record.fields.map { .init($0.name, rename($0.value, map)) }))
            case .function(let pairs):
                .function(Dictionary(uniqueKeysWithValues: pairs.map { (rename($0.key, map), rename($0.value, map)) }))
            }
        }
        let families = try projections(menu: menu).map { state in
            Set(renamings.map { map in state.map { rename($0, map) } })
        }
        return Set(families).count
    }
}

extension Array {
    fileprivate var only: Element? { count == 1 ? first : nil }
}

