import SwiftTLA
import Testing
@testable import SwiftTLAEngineModels

/// An explored graph in the numbering `ShortestTraceSearch` reads: state `n` is `snapshots[n - 1]` and edge
/// position `p` is `actions[p - 1]`. This adapter is test code; the trace function on the numbered graph
/// will own it.
private struct NumberedExploration<Machine: StateMachine> {
    var snapshots: [Machine.Snapshot] = []
    var number: [Machine.Snapshot: Int] = [:]
    var offsets = [0]
    var targets: [Int] = []
    var actions: [Machine.Action] = []
    var initial: [Int] = []

    init(_ graph: ReachabilityGraph<Machine>, initialMachines: [Machine]) {
        // The order `ReachabilityGraph` keeps privately as `initialOrder`.
        let initialOrder = initialMachines.map(\.snapshot).filter(graph.initialStates.contains)
        // Any numbering will do; this is the one `temporalChecker()` uses, then any target that is not a source.
        for snapshot in graph.transitions.keys { numbered(snapshot) }
        for edges in graph.transitions.values { for edge in edges { numbered(edge.target) } }
        for snapshot in snapshots {
            for edge in graph.transitions[snapshot] ?? [] {
                targets.append(number[edge.target] ?? 0)
                actions.append(edge.action)
            }
            offsets.append(targets.count)
        }
        initial = initialOrder.map { number[$0] ?? 0 }
    }

    private mutating func numbered(_ snapshot: Machine.Snapshot) {
        guard number[snapshot] == nil else { return }
        snapshots.append(snapshot)
        number[snapshot] = snapshots.count
    }

    /// The trace the generated search machine finds, mapped back to snapshots and actions. Nil when the
    /// search does not find the target.
    func searchTrace(to target: Machine.Snapshot) throws -> [(action: Machine.Action?, state: Machine.Snapshot)]? {
        let configuration = ShortestTraceSearch.Configuration(
            stateCount: snapshots.count, offsets: offsets, targets: targets, initial: initial, goal: number[target] ?? 0)
        var machine = try ShortestTraceSearch.Machine.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        guard machine.state.found else { return nil }
        return zip(machine.state.trace, machine.state.traceEdges).map { state, edge in
            (edge == 0 ? nil : actions[edge - 1], snapshots[state - 1])
        }
    }
}

/// Expects the generated search to choose, for every state of the graph, the trace `trace(to:)` chooses.
private func expectSameTraces<Machine: StateMachine>(_ graph: ReachabilityGraph<Machine>, initialMachines: [Machine],
                                                     _ comment: Comment, sourceLocation: SourceLocation = #_sourceLocation)
    throws where Machine.Action: Equatable {
    let numbered = NumberedExploration(graph, initialMachines: initialMachines)
    for target in graph.transitions.keys {
        let expected = try graph.trace(to: target)
        let found = try #require(try numbered.searchTrace(to: target), comment, sourceLocation: sourceLocation)
        #expect(found.map(\.state) == expected.map(\.state), comment, sourceLocation: sourceLocation)
        #expect(found.map(\.action) == expected.map(\.action), comment, sourceLocation: sourceLocation)
    }
}

/// The generated search machine, given an explored graph as numbers, chooses the same trace as
/// `ReachabilityGraph.trace(to:)`: initial states in order, sources in queue order, edges in list order,
/// the first way found.
struct ShortestTraceSearchReachabilityTraceTests {
    @Test("the search chooses the trace trace(to:) chooses to every state of the converging frontiers",
          arguments: [false, true])
    func convergingFrontiers(additionalRoot: Bool) throws {
        var initial = [try ConvergingFrontiers.Machine.makeMachine(.init(node: 1))]
        if additionalRoot { initial.append(try ConvergingFrontiers.Machine.makeMachine(.init(node: 3))) }
        let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: 130)
        try expectSameTraces(graph, initialMachines: initial, "additional root \(additionalRoot)")
    }

    @Test("the search chooses the trace trace(to:) chooses on edge-list graphs with repeated edges and repeated initial states")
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
