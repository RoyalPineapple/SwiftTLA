@testable import SwiftTLA
import Testing

/// A random choice tree for `ChoiceEnumeration`: node 1 starts a run, a node with values offered has its children
/// numbered after every node before it, and a node with none ends the run.
private func randomTree(nodes limit: Int, using generator: inout SeededGenerator) -> ChoiceEnumeration.Configuration {
    var offered = [0]
    var first = [0]
    var next = 0
    while next < offered.count {
        let count = offered.count < limit ? Int.random(in: 0...3, using: &generator) : 0
        let fits = min(count, limit - offered.count)
        offered[next] = fits
        first[next] = fits > 0 ? offered.count + 1 : 0
        offered += Array(repeating: 0, count: fits)
        first += Array(repeating: 0, count: fits)
        next += 1
    }
    return .init(offered: offered, first: first)
}

/// What `ChoiceScript.advance` did before the `ChoiceEnumeration` functions replaced it, kept here only as the witness
/// they are compared with: the next script built in place, or nil when every combination has run.
private func handWrittenNext(taken: [Int], sizes: [Int]) -> [Int]? {
    var taken = taken
    while let last = taken.last {
        if last + 1 < sizes[taken.count - 1] {
            taken[taken.count - 1] = last + 1
            return taken
        }
        taken.removeLast()
    }
    return nil
}

/// The odometer the checker runs gives the next script the hand-written one gave, and on every small choice tree it
/// runs each combination exactly once and stops.
struct ChoiceEnumerationModelTests {
    @Test("the next script is the one the hand-written odometer gave, on seeded random runs")
    func agreesWithTheHandWrittenOdometer() {
        var generator = SeededGenerator(state: 0x0D0_4E7E5)
        for _ in 0..<5_000 {
            let sizes = (0..<Int.random(in: 0...5, using: &generator)).map { _ in Int.random(in: 1...3, using: &generator) }
            let taken = sizes.map { Int.random(in: 0..<$0, using: &generator) }
            let expected = handWrittenNext(taken: taken, sizes: sizes)
            #expect(ChoiceEnumeration.hasNext(taken: taken, sizes: sizes) == (expected != nil), "\(taken) \(sizes)")
            if let expected {
                #expect(ChoiceEnumeration.nextScript(taken: taken, sizes: sizes) == expected, "\(taken) \(sizes)")
            }
        }
    }

    @Test("every combination of a step's choices runs once, and a run that offers nothing ends the step")
    func runsEveryCombinationOnce() throws {
        var script = ChoiceScript()
        script.start([])
        var seen: Set<[Int]> = []
        // Two choices, the second offering as many values as the first one's index plus one: 1 + 2 + 3 runs.
        repeat {
            let first = try script.choose(among: 3)
            let second = try script.choose(among: first + 1)
            #expect(seen.insert([first, second]).inserted)
        } while script.advance()
        #expect(seen.count == 6)
        script = ChoiceScript()
        script.start([])
        #expect(throws: Refused.self) { try script.choose(among: 0) }
        #expect(!script.advance())
    }

    @Test("mixed domains enumerate the same ordered Cartesian product as nested loops")
    func mixedDomainEnumeration() {
        for sizes in [[], [0], [1], [2, 0, 3], [2, 3, 1], [1, 2, 2]] {
            var expected: [[Int]] = [[]]
            for size in sizes { expected = expected.flatMap { prefix in (0..<size).map { prefix + [$0] } } }
            var actual: [[Int]] = []
            if ChoiceEnumeration.hasCombination(sizes: sizes) {
                var script: [Int] = []
                while true {
                    let taken = ChoiceEnumeration.fullScript(script: script, dimensions: sizes.count)
                    actual.append(taken)
                    guard ChoiceEnumeration.hasNext(taken: taken, sizes: sizes) else { break }
                    script = ChoiceEnumeration.nextScript(taken: taken, sizes: sizes)
                }
            }
            #expect(actual == expected)
        }
        #expect(ChoiceEnumeration.retainedOrderCount(orders: 4, scriptLength: 2) == 2)
        #expect(ChoiceEnumeration.rememberedOrderCount(orders: 2, position: 4) == 5)
        #expect(!ChoiceEnumeration.hasCachedOrder(orders: 2, position: 2))
        #expect(ChoiceEnumeration.reusesDraw(hasDraw: true, stillMember: true))
        #expect(!ChoiceEnumeration.reusesDraw(hasDraw: true, stillMember: false))
    }

    @Test("claims reject a repeated combination and premature exhaustion")
    func rejectsCorruptedEnumeration() throws {
        let configuration = ChoiceEnumeration.Configuration(offered: [2, 0, 0], first: [2, 0, 0])
        var machine = try ChoiceEnumeration.Machine.makeMachine(configuration: configuration)
        let actions: [ChoiceEnumeration.Action] = [.ask, .endRun, .ask, .endRun]
        for action in actions {
            try machine.send(action)
        }
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)

        var repeated = machine.state
        repeated.ended[1] = 2
        let duplicate = ChoiceEnumeration.Machine._machineForRefinement(repeated, configuration: configuration)
        #expect(try duplicate.violatedInvariants(checking: [.noCombinationRunsTwice], atLevel: 1)
            == [.noCombinationRunsTwice])

        var skipped = machine.state
        skipped.ended[2] = 0
        let premature = ChoiceEnumeration.Machine._machineForRefinement(skipped, configuration: configuration)
        #expect(try premature.violatedInvariants(checking: [.everyCombinationRuns], atLevel: 1)
            == [.everyCombinationRuns])
    }

    @Test("a stale cache entry or dropped valid prefix violates cache ownership")
    func rejectsWrongCachedPrefix() throws {
        let configuration = ChoiceEnumeration.Configuration(offered: [2, 1, 1, 0, 0], first: [2, 4, 5, 0, 0])
        var machine = try ChoiceEnumeration.Machine.makeMachine(configuration: configuration)
        try machine.send(.ask)
        try machine.send(.ask)
        try machine.send(.endRun)
        #expect(machine.state.script == [1] && machine.state.orderNodes == [1])
        var stale = machine.state
        stale.orderNodes[0] = 2
        let staleCache = ChoiceEnumeration.Machine._machineForRefinement(stale, configuration: configuration)
        #expect(try staleCache.violatedInvariants(checking: [.cachedOrdersFollowTheScript], atLevel: 1) == [.cachedOrdersFollowTheScript])
        var missing = machine.state
        missing.orderCount = 0
        missing.orderNodes = []
        let droppedCache = ChoiceEnumeration.Machine._machineForRefinement(missing, configuration: configuration)
        #expect(try droppedCache.violatedInvariants(checking: [.cachedOrdersFollowTheScript], atLevel: 1) == [.cachedOrdersFollowTheScript])
    }

    @Test("the model keeps its claims and always stops on small choice trees")
    func modelHoldsItsClaims() throws {
        var generator = SeededGenerator(state: 0x0D0_4E7E6)
        for _ in 0..<60 {
            let tree = randomTree(nodes: 9, using: &generator)
            let report = try ChoiceEnumeration.Machine.ValidationScenario.run(
                "choices", configuration: tree,
                checking: Set(ChoiceEnumeration.Machine.Property.allCases)).checkReport(maximumStates: 100_000)
            guard case .exhausted(let reached) = report.outcome else {
                Issue.record("\(tree): \(report.description)")
                continue
            }
            #expect(reached.temporalResults[.terminates]?.status == .satisfied, "\(tree)")
        }
    }
}
