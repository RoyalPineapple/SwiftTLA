@_spi(Checking) @testable import SwiftTLA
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

struct ChoiceEnumerationModelTests {
    /// All products with up to five dimensions of width one to three, plus empty domains.
    /// Adjacent rows tell us exactly where replay must end so later choices can change.
    @Test("each script replays through the first position where adjacent combinations differ")
    func orderedProducts() throws {
        var shapes: [[Int]] = [[]]
        for depth in 0..<5 {
            shapes += shapes.filter { $0.count == depth }.flatMap { prefix in
                (1...3).map { prefix + [$0] }
            }
        }
        for sizes in shapes + [[0], [2, 0, 3]] {
            let rows = sizes.reduce([[Int]()]) { prefixes, size in
                prefixes.flatMap { prefix in (0..<size).map { prefix + [$0] } }
            }
            var actual: [[Int]] = []
            ChoiceEnumeration.forEachCombination(sizes: sizes) { actual.append($0) }
            #expect(actual == rows, "sizes = \(sizes)")
            for (current, next) in zip(rows, rows.dropFirst()) {
                let changed = try #require(current.indices.first { current[$0] != next[$0] })
                #expect(ChoiceEnumeration.hasNext(taken: current, sizes: sizes))
                #expect(ChoiceEnumeration.nextScript(taken: current, sizes: sizes) == Array(next[...changed]))
            }
            if let last = rows.last { #expect(!ChoiceEnumeration.hasNext(taken: last, sizes: sizes)) }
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
        #expect(throws: Refusal(reason: "A #oneOf has no value to choose")) { try script.choose(among: 0) }
        #expect(!script.advance())
    }

    @Test("cached choices are reused only while their draw is still available")
    func cachedChoices() {
        #expect(ChoiceEnumeration.retainedOrderCount(orders: 4, scriptLength: 2) == 2)
        #expect(ChoiceEnumeration.rememberedOrderCount(orders: 2, position: 4) == 5)
        #expect(!ChoiceEnumeration.hasCachedOrder(orders: 2, position: 2))
        #expect(ChoiceEnumeration.reusesDraw(hasDraw: true, stillMember: true))
        #expect(!ChoiceEnumeration.reusesDraw(hasDraw: true, stillMember: false))
    }

    @Test("claims reject a repeated combination and premature exhaustion")
    func rejectsCorruptedEnumeration() throws {
        let configuration = ChoiceEnumeration.Configuration(offered: [2, 0, 0], first: [2, 0, 0])
        var machine = try ChoiceEnumeration.makeMachine(configuration: configuration)
        let actions: [ChoiceEnumeration.Action] = [.ask, .endRun, .ask, .endRun]
        for action in actions {
            try machine.send(action)
        }
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)

        var repeatedEnded = machine.ended
        repeatedEnded[1] = 2
        let duplicate = machine.replacing(ended: repeatedEnded)
        #expect(try duplicate.violatedInvariants(checking: [.noCombinationRunsTwice], atLevel: 1)
            == [.noCombinationRunsTwice])

        var skippedEnded = machine.ended
        skippedEnded[2] = 0
        let premature = machine.replacing(ended: skippedEnded)
        #expect(try premature.violatedInvariants(checking: [.everyCombinationRuns], atLevel: 1)
            == [.everyCombinationRuns])
    }

    @Test("a stale cache entry or dropped valid prefix violates cache ownership")
    func rejectsWrongCachedPrefix() throws {
        let configuration = ChoiceEnumeration.Configuration(offered: [2, 1, 1, 0, 0], first: [2, 4, 5, 0, 0])
        var machine = try ChoiceEnumeration.makeMachine(configuration: configuration)
        try machine.send(.ask)
        try machine.send(.ask)
        try machine.send(.endRun)
        #expect(machine.script == [1] && machine.orderNodes == [1])
        var staleOrderNodes = machine.orderNodes
        staleOrderNodes[0] = 2
        let staleCache = machine.replacing(orderNodes: staleOrderNodes)
        #expect(try staleCache.violatedInvariants(checking: [.cachedOrdersFollowTheScript], atLevel: 1) == [.cachedOrdersFollowTheScript])
        let droppedCache = machine.replacing(orderCount: 0, orderNodes: [])
        #expect(try droppedCache.violatedInvariants(checking: [.cachedOrdersFollowTheScript], atLevel: 1) == [.cachedOrdersFollowTheScript])
    }

    @Test("the model keeps its claims and always stops on small choice trees")
    func modelHoldsItsClaims() throws {
        var generator = SeededGenerator(state: 0x0D0_4E7E6)
        for _ in 0..<60 {
            let tree = randomTree(nodes: 9, using: &generator)
            let report = try CheckRequest<ChoiceEnumeration>(
                "choices", configuration: tree,
                checking: Set(ChoiceEnumeration.Property.allCases)).checkReport(maximumStates: 100_000)
            guard case .exhausted(let reached) = report.outcome else {
                Issue.record("\(tree): \(report.description)")
                continue
            }
            #expect(reached.temporalResults[.terminates]?.status == .satisfied, "\(tree)")
        }
    }
}

private extension ChoiceEnumeration {
    func replacing(orderCount orderCountValue: Int? = nil, orderNodes orderNodesValue: [Int]? = nil,
        ended endedValue: [Int]? = nil) -> Self {
        Self(offered: offered, first: first, script: script, taken: taken, sizes: sizes,
            orderCount: orderCountValue ?? orderCount, orderNodes: orderNodesValue ?? orderNodes, node: node,
            ended: endedValue ?? ended, phase: phase)
    }
}
