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
            let search = numbered.configuration(goal: nil)
            let configuration = EdgeListWalk.Configuration(
                stateCount: search.stateCount, offsets: search.offsets, targets: search.targets)
            let initial = try numbered.initial.map {
                try EdgeListWalk.Machine.makeMachine(.init(node: $0 + 1), configuration: configuration)
            }
            let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: 64)
            try expectSameTraces(graph, initialMachines: initial, "\(numbered)")
        }
    }
}
