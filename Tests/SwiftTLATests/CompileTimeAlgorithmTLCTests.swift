import Foundation
@testable import SwiftTLA
import SwiftTLANativeCompiler
import Testing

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

    private static func source(_ name: String) -> URL {
        packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/\(name).swift")
    }

    @Test("TLC checks the exported ordering model and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: orderings.indices)
    func tlcFindsTheOrderingStates(index: Int) throws {
        let scenario = DependencyOrder.Machine.ValidationScenario.run(
            "Order\(index)", configuration: .init(dependencies: Self.orderings[index]),
            checking: Set(DependencyOrder.Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try CompiledModel(contentsOf: Self.source("DependencyOrder"), declarationNamed: "DependencyOrder")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "dependency-order-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }

    @Test("TLC checks the exported closure model and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: closures.indices)
    func tlcFindsTheClosureStates(index: Int) throws {
        let closure = Self.closures[index]
        let scenario = ReachableClosure.Machine.ValidationScenario.run(
            "Closure\(index)", configuration: .init(successors: closure.successors, seeds: closure.seeds),
            checking: Set(ReachableClosure.Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try CompiledModel(contentsOf: Self.source("ReachableClosure"), declarationNamed: "ReachableClosure")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "reachable-closure-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }
}
