import Foundation
@testable import SwiftTLACompiler
@testable import SwiftTLA
import Testing
import UpstreamParity

/// The pinned TLC, run on the exported models of the compile-time algorithms, finds the states the
/// committed generated machines find.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct CompileTimeAlgorithmTLCTests {
    /// Dependencies in the models' numbering: an order with a tie-break, and a cycle behind a ready declaration.
    static let orderings: [[[Int]]] = [[[3], [], [2], [1, 2]], [[], [3, 4], [2], [3]]]
    /// A graph with a cycle, a tail and a repeated edge, and the seeds of each search.
    static let closures: [(successors: [[Int]], seeds: [Int])] = [
        ([[2], [3, 3], [1], [1]], [1]),
        ([[2], [3, 3], [1], [1]], [4, 4]),
        ([[], [1], [2]], [])
    ]

    @Test("TLC and generated dependency ordering agree on the complete labeled graph and selected outcomes",
          .enabled(if: pinnedTLCIsInstalled), arguments: orderings.indices)
    func tlcFindsTheOrderingStates(index: Int) throws {
        let scenario = CheckRequest<DependencyOrder>(
            "Order\(index)", configuration: .init(dependencies: Self.orderings[index]),
            checking: Set(DependencyOrder.Property.allCases))
        let maximumStates = 100_000
        let graph = try scenario.explore(maximumStates: maximumStates)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try checkedScenario(scenario, in: "../../Sources/EngineModels/DependencyOrder.swift")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (nativeReport, _) = try expectCompleteConfiguredTLCMatch(scenario: scenario,
            caseID: "dependency-order-\(index)", rendered: rendered, maximumStates: maximumStates, in: directory)
        #expect(nativeReport.states == graph.transitions.count)
    }

    @Test("TLC checks the exported breadth-first search with no goal, as the closures run it, and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: closures.indices)
    func tlcFindsTheClosureStates(index: Int) throws {
        let closure = Self.closures[index]
        let scenario = CheckRequest<ShortestTraceSearch>(
            "Closure\(index)", configuration: .init(successors: closure.successors, initial: closure.seeds),
            checking: Set(ShortestTraceSearch.Property.allCases))
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try checkedScenario(scenario, in: "../../Sources/EngineModels/ShortestTraceSearch.swift")
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "reachable-set-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }

    /// Depth-first searches: one root with a cycle behind a finished branch, every node as a root in order.
    static let walks: [(successors: [[Int]], roots: [Int])] = [
        ([[2, 3], [], [4], [3]], [1]),
        ([[3], [], [2], [1, 2]], [1, 2, 3, 4])
    ]

    @Test("TLC checks the exported depth-first search and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: walks.indices)
    func tlcFindsTheDepthFirstStates(index: Int) throws {
        let walk = Self.walks[index]
        let scenario = CheckRequest<PostOrderClosure>(
            "Walk\(index)", configuration: .init(successors: walk.successors, roots: walk.roots),
            checking: Set(PostOrderClosure.Property.allCases))
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try checkedScenario(scenario, in: "../../Sources/EngineModels/PostOrderClosure.swift")
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "post-order-closure-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }
}
