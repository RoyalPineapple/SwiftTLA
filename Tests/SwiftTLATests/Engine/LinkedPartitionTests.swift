@testable import SwiftTLA
import Testing

struct LinkedPartitionTests {
    @Test("The first reply agrees but only one continuation can accept a second input")
    func delayedRefusal() throws {
        // 0 and 1 lead to 2 and 3. Only 2 can take a second step. 4 has the same future as 0.
        let result = try LinkedPartition.run(.init(observations: [0, 0, 0, 0, 0],
            offsets: [0, 1, 2, 3, 3, 4], labels: [0, 0, 0, 0], targets: [2, 3, 3, 2]))
        #expect(result.done)
        #expect(result.blocks == [0, 1, 1, 3, 0])
    }

    private struct Edge {
        let label: Int
        let target: Int

        init(_ label: Int, _ target: Int) {
            self.label = label
            self.target = target
        }
    }

    private struct Graph {
        let observations: [Int]
        let edges: [[Edge]]
        var count: Int { observations.count }

        var configuration: LinkedPartition.Configuration {
            var offsets = [0]
            for row in edges { offsets.append(offsets[offsets.count - 1] + row.count) }
            let flat = edges.flatMap { $0 }
            return .init(observations: observations, offsets: offsets, labels: flat.map(\.label),
                         targets: flat.map(\.target))
        }

        // Exercise the product adapter as well as the generated engine. Every
        // typed interaction stands for a distinct label, including cycles.
        var linked: LinkedGraph {
            let rows = observations.indices.map { state in
                let observation = LinkedObservation(refused: [], failed: [], reached: [observations[state]], idle: true)
                let successors = edges[state].map { edge in
                    LinkedGraph.Edge(label: .init(role: "member", copy: nil,
                        move: .input(.init(name: "label\(edge.label)")), outputs: []), target: edge.target)
                }
                return LinkedGraph.Row(observation: observation, edges: successors)
            }
            return LinkedGraph(starts: Set(rows.indices), rows: rows, complete: true)
        }

        /// The mathematical definition, independent of the order or naming of
        /// classes. Each edge of a related source must be matched by an edge of
        /// its partner with the same label and related destination.
        func isBisimulation(_ partition: [Int]) -> Bool {
            func matches(_ left: Int, _ right: Int) -> Bool {
                edges[left].allSatisfy { edge in
                    edges[right].contains { other in
                        edge.label == other.label && partition[edge.target] == partition[other.target]
                    }
                }
            }

            return observations.indices.allSatisfy { left in
                observations.indices.allSatisfy { right in
                    partition[left] != partition[right] || (
                        observations[left] == observations[right] && matches(left, right) && matches(right, left)
                    )
                }
            }
        }
    }

    /// Enumerate every set partition once by appending the next state to an
    /// existing class or to a fresh one. No transition relation is used to
    /// construct the candidates. The definition above filters them afterwards.
    private static func partitions(_ count: Int) -> [[Int]] {
        if count == 0 { return [[]] }
        return partitions(count - 1).flatMap { prefix in
            (0...((prefix.max() ?? -1) + 1)).map { prefix + [$0] }
        }
    }

    /// Compare relations rather than the incidental numeric class names.
    private static func refines(_ lhs: [Int], _ rhs: [Int]) -> Bool {
        lhs.count == rhs.count && lhs.indices.allSatisfy { i in
            lhs.indices.allSatisfy { j in lhs[i] != lhs[j] || rhs[i] == rhs[j] }
        }
    }

    private static func samePartition(_ lhs: [Int], _ rhs: [Int]) -> Bool {
        refines(lhs, rhs) && refines(rhs, lhs)
    }

    private static func greatestBisimulation(_ graph: Graph) throws -> [Int] {
        let valid = partitions(graph.count).filter(graph.isBisimulation)
        let greatest = valid.filter { candidate in
            valid.allSatisfy { refinement in refines(refinement, candidate) }
        }
        try #require(greatest.count == 1)
        return try #require(greatest.first)
    }

    /// Walk actual generated actions. This independently accounts for the
    /// work performed by each complete round, without performing any split.
    private struct Rounds: Equatable {
        var strict = 0
        var naming = 0
        var stable = 0
        var steps = 0
    }

    private func check(_ graph: Graph, expected: [Int]? = nil, expectedRounds: Rounds? = nil) throws {
        let mathematical = try Self.greatestBisimulation(graph)
        if let expected {
            #expect(Self.samePartition(mathematical, expected))
        }
        let configuration = graph.configuration
        let generated = try LinkedPartition.run(configuration)
        #expect(generated.done)
        #expect(graph.isBisimulation(generated.blocks))
        #expect(Self.samePartition(generated.blocks, mathematical))

        let product = try graph.linked.partition(budget: defaultCheckStateLimit)
        #expect(product.defect(in: graph.linked) == nil)
        #expect(Self.samePartition(product.mapping, mathematical))

        var machine = try LinkedPartition.Machine.makeMachine(configuration: configuration)
        var rounds = Rounds()
        while !machine.state.done {
            try #require(rounds.steps < configuration.stepBound)
            let before = machine.state
            let successors = try machine.successors()
            try #require(successors.count == 1)
            let taken = try #require(successors.first)
            let after = taken.machine.state
            rounds.steps += 1
            switch taken.action {
            case .Terminating:
                Issue.record("The terminal stutter was enabled before stability")
                return
            case .saturate:
                #expect(before.position < graph.count)
                #expect(after.position == before.position + 1)
                #expect(after.blocks == before.blocks && after.next.isEmpty)
                #expect(!after.done)
            case .classify:
                #expect(before.next.count < graph.count)
                #expect(after.next.count == before.next.count + 1)
                #expect(Array(after.next.dropLast()) == before.next)
                #expect(after.blocks == before.blocks)
                #expect(after.representatives.count == Set(after.next).count)
                #expect(Set(after.representatives.values) == Set(after.next))
                #expect(!after.done)
            case .finishRound:
                #expect(before.next.count == graph.count)
                #expect(after.blocks == before.next)
                #expect(after.next.isEmpty)
                #expect(after.representatives.isEmpty)
                #expect(Self.refines(after.blocks, before.blocks))
                let grew = Set(after.blocks).count > Set(before.blocks).count
                if grew {
                    rounds.strict += 1
                    #expect(!after.done)
                } else if before.blocks != after.blocks {
                    rounds.naming += 1
                    #expect(Self.samePartition(after.blocks, before.blocks))
                    #expect(!after.done)
                } else {
                    rounds.stable += 1
                    #expect(after.done)
                    #expect(graph.isBisimulation(after.blocks))
                }
            }
            machine = taken.machine
            #expect(try machine.violatedInvariants(checking: [.stable, .phaseMatchesRows], atLevel: rounds.steps).isEmpty)
        }

        #expect(machine.state.blocks == generated.blocks)
        let terminal = try machine.successors()
        #expect(terminal.map(\.action) == [.Terminating])
        #expect(terminal.first?.machine.snapshot == machine.snapshot)
        #expect(rounds.naming <= 1)
        #expect(rounds.strict <= graph.count - 1)
        #expect(rounds.stable == 1)
        #expect(rounds.steps == (rounds.strict + rounds.naming + rounds.stable) * (2 * graph.count + 1))
        #expect(rounds.steps <= configuration.stepBound)
        if let expectedRounds { #expect(rounds == expectedRounds) }
    }

    @Test("Enumerated partitions agree with the generated relation on cyclic, branching and delayed-split graphs")
    func independentPartitions() throws {
        let delayed = Graph(observations: [0, 0, 0, 0, 0], edges: [
            [.init(0, 2)], [.init(0, 3)], [.init(0, 3)], [], [.init(0, 2)]
        ])
        try check(delayed, expected: [0, 1, 1, 3, 0],
                  expectedRounds: Rounds(strict: 2, naming: 0, stable: 1, steps: 33))

        let cyclic = Graph(observations: [0, 0, 0, 1], edges: [
            [.init(0, 0), .init(0, 1)], [.init(0, 0)], [.init(1, 2)], [.init(0, 3)]
        ])
        try check(cyclic, expected: [0, 0, 2, 3],
                  expectedRounds: Rounds(strict: 1, naming: 0, stable: 1, steps: 18))

        let branching = Graph(observations: [0, 0, 0, 1, 0], edges: [
            [.init(0, 2), .init(0, 3)], [.init(0, 2)], [.init(1, 2)], [.init(1, 3)],
            [.init(0, 3), .init(0, 2)]
        ])
        try check(branching, expected: [0, 1, 2, 3, 0],
                  expectedRounds: Rounds(strict: 1, naming: 0, stable: 1, steps: 22))

        let naming = Graph(observations: [1, 1, 0], edges: [[], [], []])
        try check(naming, expected: [0, 0, 2],
                  expectedRounds: Rounds(strict: 0, naming: 1, stable: 1, steps: 14))

        // Negative controls: premature completion on one block is unsound,
        // and returning only singleton blocks fails maximality on this graph.
        let premature = [0, 0, 0, 0, 0]
        #expect(!delayed.isBisimulation(premature))
        let noMerging = Array(0..<delayed.count)
        #expect(delayed.isBisimulation(noMerging))
        #expect(!Self.samePartition(noMerging, try Self.greatestBisimulation(delayed)))
    }

    @Test("Independent Inventory scopes merge different pairs, while a shared service distinguishes all three")
    func inventoryScopes() throws {
        // Available, exhausted with bit zero, exhausted with bit one. Each reply can lead
        // to either exhausted state. The operation and its answer together form a label.
        func reply(_ label: Int) -> [Edge] { [Edge(label, 1), Edge(label, 2)] }
        let reserve = [reply(0), reply(1), reply(0)]
        let remove = [reply(2), reply(3), reply(3)]
        let both = reserve.indices.map { reserve[$0] + remove[$0] }
        try check(Graph(observations: [0, 0, 0], edges: reserve), expected: [0, 1, 0])
        try check(Graph(observations: [0, 0, 0], edges: remove), expected: [0, 1, 1])
        try check(Graph(observations: [0, 0, 0], edges: both), expected: [0, 1, 2])
    }

    @Test("Classification keeps the first representative across reordered and duplicate edges")
    func repeatedSignatures() throws {
        let graph = Graph(observations: [0, 0, 0, 0, 4], edges: [
            [Edge(0, 2), Edge(1, 3), Edge(0, 2)],
            [Edge(1, 3), Edge(0, 2)],
            [Edge(1, 3), Edge(0, 4)],
            [],
            []
        ])
        try check(graph, expected: [0, 0, 2, 3, 4])
        let result = try LinkedPartition.run(graph.configuration)
        #expect(result.blocks == [0, 0, 2, 3, 4])
    }

    @Test("Every directed two-state graph with one label and either observation relation has its greatest bisimulation")
    func exhaustiveTwoStateGraphs() throws {
        for mask in 0..<16 {
            let edges = (0..<2).map { source in
                (0..<2).compactMap { target in
                    mask & (1 << (source * 2 + target)) != 0 ? Edge(0, target) : nil
                }
            }
            try check(Graph(observations: [0, 0], edges: edges))
            try check(Graph(observations: [0, 1], edges: edges))
        }
    }
}
