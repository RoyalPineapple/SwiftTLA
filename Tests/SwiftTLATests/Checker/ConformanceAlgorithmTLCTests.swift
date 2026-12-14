import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// The pinned TLC, run on the exported models of the algorithms the conformance tools run, finds the
/// states the committed generated machines find.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct ConformanceAlgorithmTLCTests {
    /// Bipartite graphs in the model's numbering: an augmenting path through two earlier vertices with a
    /// repeated candidate, a failure behind a matched vertex, and no vertices.
    static let matchings: [(candidates: [[Int]], rightCount: Int)] = [
        ([[2, 3], [1, 2, 2], [1]], 3),
        ([[1, 2], [1], [1]], 2),
        ([], 0)
    ]

    private static func source(_ name: String) -> URL {
        packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/\(name).swift")
    }

    @Test("TLC checks the exported bipartite matching model and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: matchings.indices)
    func tlcFindsTheMatchingStates(index: Int) throws {
        let matching = Self.matchings[index]
        let scenario = BipartiteMatching.Machine.ValidationScenario.run(
            "Matching\(index)", configuration: .init(candidates: matching.candidates, rightCount: matching.rightCount),
            checking: Set(BipartiteMatching.Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try CompiledModel(contentsOf: Self.source("BipartiteMatching"), declarationNamed: "BipartiteMatching")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "bipartite-matching-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }
}
