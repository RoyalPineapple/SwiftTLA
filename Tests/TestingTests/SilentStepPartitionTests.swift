@testable import SwiftTLA
import Testing

/// A member's own steps that send nothing are silent. The partition may then join states that differ only in
/// whether such a step has happened yet: branching bisimulation. Each result here is compared with the coarsest
/// partition that satisfies the textbook definition, found by trying every partition of the states.
struct SilentStepPartitionTests {
    private struct Edge: Hashable {
        let label: Int
        let target: Int
        let silent: Bool
    }

    private struct Graph {
        let observations: [Int]
        let edges: [[Edge]]
        var count: Int { observations.count }

        /// Silent steps go only to a lower-numbered state or stay put, so increasing order puts targets first.
        var configuration: LinkedPartition.Configuration {
            var offsets = [0]
            for row in edges { offsets.append(offsets[offsets.count - 1] + row.count) }
            let flat = edges.flatMap { $0 }
            return .init(observations: observations, offsets: offsets, labels: flat.map(\.label), targets: flat.map(\.target),
                         silent: flat.map(\.silent), order: Array(0..<count), rank: Array(0..<count))
        }

        /// The same graph as the checker records it: a silent step is a member's own step that sends nothing.
        var linked: LinkedGraph {
            let rows = observations.indices.map { state in
                let observation = LinkedObservation(refused: [], failed: [], reached: [observations[state]], idle: true)
                let successors = edges[state].map { edge in
                    let call = FormalActionCall(name: "label\(edge.label)")
                    let output = TransitionEffectObservation(edge.label, named: "out", fields: [])
                    return LinkedGraph.Edge(label: .init(role: "member", copy: nil,
                        move: edge.silent ? .inside(edge.label + 1, call) : .input(call),
                        outputs: edge.silent ? [] : [output]), target: edge.target)
                }
                return LinkedGraph.Row(observation: observation, edges: successors)
            }
            return LinkedGraph(starts: Set(rows.indices), rows: rows, complete: true)
        }

        /// States `left` reaches by silent steps that stay in its class, itself included.
        func settling(_ left: Int, _ partition: [Int]) -> Set<Int> {
            var seen: Set<Int> = [left], frontier = [left]
            while let state = frontier.popLast() {
                for edge in edges[state] where edge.silent && edge.target != state
                    && partition[edge.target] == partition[left] {
                    if seen.insert(edge.target).inserted { frontier.append(edge.target) }
                }
            }
            return seen
        }

        /// Branching bisimulation, as the definition states it: related states observe alike, and when one takes a
        /// step the other can follow after silent steps that keep it related, unless the step is silent and stays
        /// in the class.
        func isBranchingBisimulation(_ partition: [Int]) -> Bool {
            func follows(_ left: Int, _ right: Int) -> Bool {
                edges[left].allSatisfy { edge in
                    // A silent step to the same state can repeat forever: the other state must be able to as well.
                    if edge.silent && edge.target != left && partition[edge.target] == partition[left] { return true }
                    return settling(right, partition).contains { middle in
                        edges[middle].contains { other in
                            other.label == edge.label && other.silent == edge.silent
                                && partition[other.target] == partition[edge.target]
                                // Spinning in place is matched only by spinning in place.
                                && (edge.target != left || !edge.silent || other.target == middle)
                        }
                    }
                }
            }
            return observations.indices.allSatisfy { left in
                observations.indices.allSatisfy { right in
                    partition[left] != partition[right]
                        || (observations[left] == observations[right] && follows(left, right) && follows(right, left))
                }
            }
        }
    }

    private static func partitions(_ count: Int) -> [[Int]] {
        if count == 0 { return [[]] }
        return partitions(count - 1).flatMap { prefix in
            (0...((prefix.max() ?? -1) + 1)).map { prefix + [$0] }
        }
    }

    /// The union of branching bisimulations is one, so the valid partition with the fewest classes is the greatest.
    private static func greatest(_ graph: Graph) throws -> [Int] {
        let valid = partitions(graph.count).filter(graph.isBranchingBisimulation)
        return try #require(valid.min { Set($0).count < Set($1).count })
    }

    private static func samePartition(_ left: [Int], _ right: [Int]) -> Bool {
        left.indices.allSatisfy { i in left.indices.allSatisfy { j in (left[i] == left[j]) == (right[i] == right[j]) } }
    }

    private func check(_ graph: Graph, expected: [Int]? = nil) throws {
        let greatest = try Self.greatest(graph)
        if let expected { #expect(Self.samePartition(greatest, expected)) }
        let generated = try LinkedPartition.run(graph.configuration)
        #expect(generated.done)
        #expect(Self.samePartition(generated.blocks, greatest))
        let product = try graph.linked.partition(budget: defaultCheckStateLimit)
        #expect(product.defect(in: graph.linked) == nil)
        #expect(Self.samePartition(product.mapping, greatest))
        for (block, witness) in product.witnesses.enumerated() {
            #expect(product.mapping[witness] == block)
            #expect(!graph.edges[witness].contains { $0.silent && $0.target != witness && product.mapping[$0.target] == block })
        }
    }

    @Test("A state before a silent step joins the state after it when nothing else tells them apart")
    func kitchenPreparing() throws {
        // 0 takes an order to 2. 2 starts cooking silently, reaching 1. 1 calls the order and returns to 0.
        let graph = Graph(observations: [0, 0, 0], edges: [
            [Edge(label: 0, target: 2, silent: false)],
            [Edge(label: 1, target: 0, silent: false)],
            [Edge(label: 2, target: 1, silent: true)]
        ])
        try check(graph, expected: [0, 1, 1])
        // The class stands as the state after the silent step, which shows the call directly.
        #expect(try graph.linked.partition(budget: defaultCheckStateLimit).witnesses == [0, 1])
    }

    @Test("A silent step that loses a choice keeps its source apart")
    func silentChoiceLost() throws {
        // 2 can still take label 0 or, silently, commit to 1, which can only take label 1.
        let graph = Graph(observations: [0, 0, 0], edges: [
            [],
            [Edge(label: 1, target: 0, silent: false)],
            [Edge(label: 0, target: 0, silent: false), Edge(label: 1, target: 0, silent: false),
             Edge(label: 2, target: 1, silent: true)]
        ])
        try check(graph, expected: [0, 1, 2])
    }

    @Test("A silent step to a state with a different observation is a step of its own")
    func silentStepSeen() throws {
        let graph = Graph(observations: [1, 0], edges: [[], [Edge(label: 2, target: 0, silent: true)]])
        try check(graph, expected: [0, 1])
    }

    @Test("A state that can spin silently in place stays apart from one that stops")
    func silentSpin() throws {
        // 0 can retry silently forever, 1 stops: equal observations, but joining them would hide a stop.
        let graph = Graph(observations: [0, 0], edges: [[Edge(label: 2, target: 0, silent: true)], []])
        try check(graph, expected: [0, 1])
    }

    @Test("Silent steps that can repeat forever are treated as ordinary steps")
    func silentCycle() throws {
        // 0 and 1 step silently to each other: the checker falls back to strong bisimulation, which joins them.
        let graph = Graph(observations: [0, 0, 0], edges: [
            [Edge(label: 2, target: 1, silent: true), Edge(label: 0, target: 2, silent: false)],
            [Edge(label: 2, target: 0, silent: true), Edge(label: 0, target: 2, silent: false)],
            []
        ])
        let product = try graph.linked.partition(budget: defaultCheckStateLimit)
        #expect(product.defect(in: graph.linked) == nil)
        #expect(Self.samePartition(product.mapping, [0, 0, 2]))
    }

    @Test("Generated graphs of up to five states get the greatest branching bisimulation")
    func generatedGraphs() throws {
        var seed: UInt64 = 0x5EED
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        for _ in 0..<400 {
            let count = 2 + next(4)
            let observations = (0..<count).map { _ in next(4) == 0 ? 1 : 0 }
            let edges = (0..<count).map { source in
                (0..<next(4)).map { _ in
                    let target = next(count)
                    let silent = target <= source && next(2) == 0
                    return Edge(label: silent ? 2 : next(2), target: target, silent: silent)
                }
            }
            try check(Graph(observations: observations, edges: edges))
        }
    }
}
