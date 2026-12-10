import Foundation
import SwiftTLA
@testable import SwiftTLAEngineModels
import SwiftTLANativeCompiler
import Testing

/// The pinned TLC, run on the delivery model's exported TLA+, finds the states our checker finds.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct EffectDeliveryTLCTests {
    @Test("TLC checks the exported delivery model and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled),
          arguments: zip([1, 2, 2], [0, 1, 2]))
    func tlcFindsTheStatesOurCheckerFinds(maximumRequests: Int, maximumNesting: Int) throws {
        let scenario = EffectDelivery.Machine.ValidationScenario.run(
            "Requests\(maximumRequests)Nesting\(maximumNesting)",
            configuration: .init(maximumRequests: maximumRequests, maximumNesting: maximumNesting),
            checking: Set(EffectDelivery.Machine.Property.allCases), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 1_000_000)
        #expect(graph.safetyViolations.isEmpty)

        let source = packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/EffectDelivery.swift")
        let rendered = try CompiledModel(contentsOf: source, declarationNamed: "EffectDelivery")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(
            rendered, id: "effect-delivery-\(maximumRequests)-\(maximumNesting)")
        #expect(distinct == graph.transitions.count, "TLC and the native checker disagree on the state count\n\(stdout)")
        print("EffectDelivery: \(maximumRequests) requests, nesting \(maximumNesting), "
            + "native \(graph.transitions.count) states, TLC \(distinct)")
    }
}
