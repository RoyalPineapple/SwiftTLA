import SwiftTLA
import Testing
@testable import SwiftTLAEngineModels

extension EdgeListWalk {
    static func selected(node: Int, configuration: Configuration) throws -> Self {
        try Self(validating: .init(stateCount: configuration.stateCount, offsets: configuration.offsets,
                              targets: configuration.targets, node: node), configuredWith: configuration)
    }
}

private func edgeListMachines(_ numbered: SearchGraph) throws -> [EdgeListWalk] {
    let search = numbered.configuration(goal: nil)
    let configuration = EdgeListWalk.Configuration(
        stateCount: search.stateCount, offsets: search.offsets, targets: search.targets)
    return try numbered.initial.map {
        try EdgeListWalk.selected(node: $0 + 1, configuration: configuration)
    }
}

private func expectReplay(
    _ trace: [(action: EdgeListWalk.Action?, state: EdgeListWalk)],
    from initial: EdgeListWalk, to target: EdgeListWalk, in numbered: SearchGraph,
    _ comment: Comment
) throws {
    let first = try #require(trace.first, comment)
    #expect(first.action == nil, comment)
    #expect(first.state == initial.snapshot, comment)

    let labels: [EdgeListWalk.Action] = [.followEdge1, .followEdge2, .followEdge3, .followEdge4]
    var node = initial.node - 1
    var machine = initial
    for step in trace.dropFirst() {
        let label = try #require(step.action, comment)
        let column = try #require(labels.firstIndex(of: label), comment)
        let row = numbered.successors[node]
        try #require(row.indices.contains(column), comment)
        node = row[column]
        #expect(step.state.node == node + 1, comment)
        try machine.send(label)
        #expect(machine.snapshot == step.state, comment)
    }
    #expect(machine.snapshot == target, comment)
}

private func expectTiedTrace(
    _ numbered: SearchGraph, states: [Int], labels: [EdgeListWalk.Action]
) throws {
    let initial = try edgeListMachines(numbered)
    let first = try #require(states.first)
    let last = try #require(states.last)
    let start = try #require(initial.first { $0.node == first + 1 })
    let target = try EdgeListWalk.selected(node: last + 1, configuration: start.configuration).snapshot
    let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: numbered.successors.count + 1)
    let trace = try graph.trace(to: target)
    try #require(trace.map { $0.state.node - 1 } == states, "\(numbered)")
    try #require(trace.map(\.action) == [nil] + labels.map(Optional.some), "\(numbered)")
    try expectReplay(trace, from: start, to: target, in: numbered, "\(numbered)")
}

struct ShortestTraceSearchReachabilityTraceTests {
    @Test("shortest traces replay with repeated edges and repeated initial states")
    func edgeListGraphs() throws {
        var generator = SeededGenerator(state: 0x7_2ACE)
        var graphs: [SearchGraph] = [
            // Two ways of the same length to state 3: the edge listed first wins.
            .init(successors: [[1, 2], [3], [3], []], initial: [0]),
            // A long way and a short way to state 4, listed long way first.
            .init(successors: [[1, 4], [2], [3], [4], []], initial: [0]),
            // Repeated edges, edges to the source itself, and initial states repeated and out of order.
            .init(successors: [[0, 0, 1, 1], [1, 3, 3], [0], [2, 2]], initial: [3, 1, 3]),
            // The nearer initial state is listed second.
            .init(successors: [[1], [2], [3], [], [3]], initial: [0, 4])
        ]
        for _ in 0..<100 {
            let states = Int.random(in: 1...12, using: &generator)
            let successors = (0..<states).map { _ in
                (0..<Int.random(in: 0...4, using: &generator)).map { _ in Int.random(in: 0..<states, using: &generator) }
            }
            graphs.append(.init(successors: successors, initial: (0..<Int.random(in: 1...3, using: &generator)).map { _ in
                Int.random(in: 0..<states, using: &generator)
            }))
        }
        for numbered in graphs {
            let initial = try edgeListMachines(numbered)
            let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: 64)
            let distances = numbered.fewestEdges()
            for target in graph.transitions.keys {
                let trace = try graph.trace(to: target)
                let start = try #require(initial.first { $0.snapshot == trace.first?.state })
                let distance = try #require(distances[target.node - 1])
                #expect(trace.count == distance + 1)
                try expectReplay(trace, from: start, to: target, in: numbered, "\(numbered)")
            }
        }
    }

    @Test("public traces match minimum distances and replay their labels on every directed graph through three states",
          arguments: 1...3)
    func replaysEverySmallSingleSourceGraph(count: Int) throws {
        let graphs = SearchGraph.all(count: count).filter { $0.initial.count == 1 }
        #expect(graphs.count == count * (1 << (count * count)))
        for numbered in graphs {
            let distances = numbered.fewestEdges()
            let initial = try edgeListMachines(numbered)
            let start = try #require(initial.first)
            let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: count + 1)
            for (goal, distance) in distances.enumerated() {
                let comment: Comment = "\(numbered), goal \(goal)"
                let target = try EdgeListWalk.selected(node: goal + 1, configuration: start.configuration).snapshot
                if let distance {
                    let trace = try graph.trace(to: target)
                    #expect(trace.count == distance + 1, comment)
                    try expectReplay(trace, from: start, to: target, in: numbered, comment)
                } else {
                    #expect(throws: ExplorationError.traceTargetNotReachable, comment) {
                        try graph.trace(to: target)
                    }
                }
            }
        }
    }

    @Test func emptyGraphHasNoTrace() throws {
        #expect(try shortestTrace(offsets: [0], targets: [], initial: [], goal: 0) == nil)
    }

    @Test("the first parallel edge supplies the action label after reordering the row", arguments: [false, true])
    func parallelEdgeOrder(selfLoopFirst: Bool) throws {
        let row = selfLoopFirst ? [0, 1, 1] : [1, 1, 0]
        let graph = SearchGraph(successors: [row, []], initial: [0])
        try expectTiedTrace(graph, states: [0, 1], labels: [selfLoopFirst ? .followEdge2 : .followEdge1])
    }

    @Test("the first source supplies the path when two sources are equally close", arguments: [false, true])
    func equalDistanceSources(reversed: Bool) throws {
        let graph = SearchGraph(successors: [[2], [1, 2], []], initial: reversed ? [1, 0] : [0, 1])
        try expectTiedTrace(graph, states: [reversed ? 1 : 0, 2], labels: [reversed ? .followEdge2 : .followEdge1])
    }

    @Test func reversedAdjacencySelectsTheOtherShortestRoute() throws {
        // The fixed-graph test lists 1 before 2. Listing 2 first must send this path through 2 instead.
        let graph = SearchGraph(successors: [[2, 1], [3], [3], []], initial: [0])
        try expectTiedTrace(graph, states: [0, 2, 3], labels: [.followEdge1, .followEdge1])
        print("Semantic probe · shortest-tie · states=0,2,3")
    }
}
