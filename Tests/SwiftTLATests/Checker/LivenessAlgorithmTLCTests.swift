import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// The pinned TLC, run on the exported models of the algorithms the liveness checker runs, finds the
/// states the committed generated machines find.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct LivenessAlgorithmTLCTests {
    /// Graphs in the models' numbering: two components behind a self-loop, edges read in decreasing order
    /// with a repeat, and a state with no edges.
    static let componentGraphs: [[[Int]]] = [[[2, 1], [3], [2, 4], []], [[3, 2, 2], [1], [1]], [[]]]

    private static func source(_ name: String) -> URL {
        packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/\(name).swift")
    }

    @Test("TLC checks the exported strongly connected components model and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: componentGraphs.indices)
    func tlcFindsTheComponentStates(index: Int) throws {
        let scenario = StronglyConnectedComponents.Machine.ValidationScenario.run(
            "Components\(index)", configuration: .init(successors: Self.componentGraphs[index]),
            checking: Set(StronglyConnectedComponents.Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try CompiledModel(contentsOf: Self.source("StronglyConnectedComponents"),
                                         declarationNamed: "StronglyConnectedComponents")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "strongly-connected-components-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }
}
