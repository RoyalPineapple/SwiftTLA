import Foundation
import SortedMergeExampleModel
import SwiftTLA
import SwiftTLANativeCompiler
import Testing

/// The pinned TLC, run on the sorted-merge example's exported TLA+, finds the states the generated machine finds.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct SortedMergeTLCTests {
    @Test("TLC checks the exported merge model and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled), arguments: SortedMergeChecks.scenarios.indices)
    func tlcFindsTheStatesTheGeneratedMachineFinds(index: Int) throws {
        let scenario = SortedMergeChecks.scenarios[index]
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)

        let source = packageRoot()
            .appendingPathComponent("Examples/ApplePlatformExamples/Sources/MergeAlgorithm/SortedMerge.swift")
        let rendered = try CompiledModel(contentsOf: source, declarationNamed: "SortedMerge")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "sorted-merge-\(index)")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
        print("SortedMerge: \(scenario.name), generated machine \(graph.transitions.count) states, TLC \(distinct)")
    }
}
