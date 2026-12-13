import SwiftTLA
import Testing
@testable import SwiftTLAEngineModels

/// A shortest trace found by a breadth-first search written here in plain Swift, over the graph's public
/// edges: initial states in order, sources in queue order, edges in list order, the first way found.
/// This is the witness; it shares no code with the generated search the product runs.
private func plainTrace<Machine: StateMachine>(
    _ graph: ReachabilityGraph<Machine>, initialMachines: [Machine], to target: Machine.Snapshot
) -> [(action: Machine.Action?, state: Machine.Snapshot)]? {
    var queue = initialMachines.map(\.snapshot).filter(graph.initialStates.contains)
    var visited = Set(queue)
    var foundFrom: [Machine.Snapshot: (source: Machine.Snapshot, action: Machine.Action)] = [:]
    var index = 0
    search: while !visited.contains(target), index < queue.count {
        let source = queue[index]
        index += 1
        for edge in graph.transitions[source] ?? [] where visited.insert(edge.target).inserted {
            foundFrom[edge.target] = (source, edge.action)
            if edge.target == target { break search }
            queue.append(edge.target)
        }
    }
    guard visited.contains(target) else { return nil }
    var trace: [(action: Machine.Action?, state: Machine.Snapshot)] = []
    var current = target
    while let step = foundFrom[current] {
        trace.append((step.action, current))
        current = step.source
    }
    trace.append((nil, current))
    return trace.reversed()
}

/// Expects `trace(to:)`, which runs the generated search, to choose the plain search's trace to every state.
private func expectSameTraces<Machine: StateMachine>(_ graph: ReachabilityGraph<Machine>, initialMachines: [Machine],
                                                     _ comment: Comment, sourceLocation: SourceLocation = #_sourceLocation)
    throws where Machine.Action: Equatable {
    for target in graph.transitions.keys {
        let found = try graph.trace(to: target)
        let expected = try #require(plainTrace(graph, initialMachines: initialMachines, to: target), comment,
                                    sourceLocation: sourceLocation)
        #expect(found.map(\.state) == expected.map(\.state), comment, sourceLocation: sourceLocation)
        #expect(found.map(\.action) == expected.map(\.action), comment, sourceLocation: sourceLocation)
    }
}

private func edgeListMachines(_ numbered: NumberedGraph) throws -> [EdgeListWalk.Machine] {
    let search = numbered.configuration(goal: nil)
    let configuration = EdgeListWalk.Configuration(
        stateCount: search.stateCount, offsets: search.offsets, targets: search.targets)
    return try numbered.initial.map {
        try EdgeListWalk.Machine.makeMachine(.init(node: $0 + 1), configuration: configuration)
    }
}

private func expectReplay(
    _ trace: [(action: EdgeListWalk.Action?, state: EdgeListWalk.Machine.Snapshot)],
    from initial: EdgeListWalk.Machine, to target: EdgeListWalk.Machine.Snapshot, in numbered: NumberedGraph,
    _ comment: Comment
) throws {
    let first = try #require(trace.first, comment)
    #expect(first.action == nil, comment)
    #expect(first.state == initial.snapshot, comment)

    let labels: [EdgeListWalk.Action] = [.followEdge1, .followEdge2, .followEdge3, .followEdge4]
    var node = initial.state.node - 1
    var machine = initial
    for step in trace.dropFirst() {
        let label = try #require(step.action, comment)
        let column = try #require(labels.firstIndex(of: label), comment)
        let row = numbered.successors[node]
        try #require(row.indices.contains(column), comment)
        node = row[column]
        #expect(step.state.state.node == node + 1, comment)
        try machine.send(label)
        #expect(machine.snapshot == step.state, comment)
    }
    #expect(machine.snapshot == target, comment)
}

private func expectTiedTrace(
    _ numbered: NumberedGraph, states: [Int], labels: [EdgeListWalk.Action]
) throws {
    let initial = try edgeListMachines(numbered)
    let first = try #require(states.first)
    let last = try #require(states.last)
    let start = try #require(initial.first { $0.state.node == first + 1 })
    let target = try EdgeListWalk.Machine.makeMachine(.init(node: last + 1), configuration: start.configuration).snapshot
    let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: numbered.successors.count + 1)
    let trace = try graph.trace(to: target)
    try #require(trace.map { $0.state.state.node - 1 } == states, "\(numbered)")
    try #require(trace.map(\.action) == [nil] + labels.map(Optional.some), "\(numbered)")
    try expectReplay(trace, from: start, to: target, in: numbered, "\(numbered)")
}

/// `ReachabilityGraph.trace(to:)` runs the search machine generated from the `ShortestTraceSearch` model.
/// It chooses the trace a plain breadth-first search chooses: initial states in order, sources in queue
/// order, edges in list order, the first way found.
struct ShortestTraceSearchReachabilityTraceTests {
    @Test("trace(to:) chooses the plain search's trace to every state of the converging frontiers",
          arguments: [false, true])
    func convergingFrontiers(additionalRoot: Bool) throws {
        var initial = [try ConvergingFrontiers.Machine.makeMachine(.init(node: 1))]
        if additionalRoot { initial.append(try ConvergingFrontiers.Machine.makeMachine(.init(node: 3))) }
        let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: 130)
        try expectSameTraces(graph, initialMachines: initial, "additional root \(additionalRoot)")
    }

    @Test("trace(to:) chooses the plain search's trace on edge-list graphs with repeated edges and repeated initial states")
    func edgeListGraphs() throws {
        var generator = SeededGenerator(state: 0x7_2ACE)
        var graphs: [NumberedGraph] = [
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
            try expectSameTraces(graph, initialMachines: initial, "\(numbered)")
        }
    }

    @Test("public traces match minimum distances and replay their labels on every directed graph through three states",
          arguments: 1...3)
    func replaysEverySmallSingleSourceGraph(count: Int) throws {
        let graphs = NumberedGraph.all(count: count).filter { $0.initial.count == 1 }
        #expect(graphs.count == count * (1 << (count * count)))
        for numbered in graphs {
            let distances = numbered.fewestEdges()
            let initial = try edgeListMachines(numbered)
            let start = try #require(initial.first)
            let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: count + 1)
            for (goal, distance) in distances.enumerated() {
                let comment: Comment = "\(numbered), goal \(goal)"
                let target = try EdgeListWalk.Machine.makeMachine(
                    .init(node: goal + 1), configuration: start.configuration).snapshot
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
        let graph = NumberedGraph(successors: [row, []], initial: [0])
        try expectTiedTrace(graph, states: [0, 1], labels: [selfLoopFirst ? .followEdge2 : .followEdge1])
    }

    @Test("the first source supplies the path when two sources are equally close", arguments: [false, true])
    func equalDistanceSources(reversed: Bool) throws {
        let graph = NumberedGraph(successors: [[2], [1, 2], []], initial: reversed ? [1, 0] : [0, 1])
        try expectTiedTrace(graph, states: [reversed ? 1 : 0, 2], labels: [reversed ? .followEdge2 : .followEdge1])
    }

    @Test func reversedAdjacencySelectsTheOtherShortestRoute() throws {
        // The fixed-graph test lists 1 before 2. Listing 2 first must send this path through 2 instead.
        let graph = NumberedGraph(successors: [[2, 1], [3], [3], []], initial: [0])
        try expectTiedTrace(graph, states: [0, 2, 3], labels: [.followEdge1, .followEdge1])
        print("Semantic probe · shortest-tie · states=0,2,3")
    }
}
