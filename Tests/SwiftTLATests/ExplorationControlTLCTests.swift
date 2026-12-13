import Foundation
import SwiftTLA
@testable import SwiftTLAEngineModels
import SwiftTLANativeCompiler
import Testing

/// The pinned TLC, run on the control model's exported TLA+, finds the states our checker finds.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct ExplorationControlTLCTests {
    @Test("TLC checks the exported control model and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled),
          arguments: [1, 2, 3])
    func tlcFindsTheStatesOurCheckerFinds(budget: Int) throws {
        let scenario = ExplorationControl.Machine.ValidationScenario.run(
            "Budget\(budget)", configuration: .init(budget: budget),
            checking: Set(ExplorationControl.Machine.Property.allCases), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)

        let source = packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/ExplorationControl.swift")
        let rendered = try CompiledModel(contentsOf: source, declarationNamed: "ExplorationControl")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "exploration-control-\(budget)")
        try #require(distinct == graph.transitions.count, "TLC and the native checker disagree on the state count\n\(stdout)")
        print("Semantic probe · exploration-budget-\(budget) · TLC=completed")
        print("ExplorationControl: budget \(budget), native \(graph.transitions.count) states, TLC \(distinct)")
    }
}
