import Foundation
import SwiftTLA
@testable import SwiftTLAEngineModels
import SwiftTLACompiler
import Testing

/// The pinned TLC, run on the search model's exported TLA+, finds the states the generated machine finds.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct ShortestTraceSearchTLCTests {
    /// A graph and the goal of the search, in plain Swift's numbering from zero.
    static let searches: [(graph: NumberedGraph, goal: Int?)] = [
        // A long way and a short way to state 4, with and without a goal.
        (.init(successors: [[1, 4], [2], [3], [4], []], initial: [0]), nil),
        (.init(successors: [[1, 4], [2], [3], [4], []], initial: [0]), 4),
        // Repeated edges, edges to the source itself and a repeated initial state.
        (.init(successors: [[0, 0, 1, 1], [1, 3, 3], [0], [2, 2]], initial: [3, 1, 3]), 0),
        // A goal that no initial state reaches.
        (.init(successors: [[1], [0], [0]], initial: [0]), 2)
    ]

    @Test("TLC checks the exported search model and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: searches.indices)
    func tlcFindsTheStatesTheGeneratedMachineFinds(index: Int) throws {
        let search = Self.searches[index]
        let scenario = SwiftTLAEngineModels.ShortestTraceSearch.Machine.ValidationScenario.run(
            "Search\(index)", configuration: search.graph.configuration(goal: search.goal),
            checking: Set(SwiftTLAEngineModels.ShortestTraceSearch.Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)

        let source = packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/ShortestTraceSearch.swift")
        let rendered = try CompiledModel(contentsOf: source, declarationNamed: "ShortestTraceSearch")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "shortest-trace-search-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
        print("ShortestTraceSearch: search \(index), generated machine \(graph.transitions.count) states, TLC \(distinct)")
    }
}
