import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// The pinned TLC, run on the export of a model whose guard, step and invariants call helper functions, finds
/// the states the generated machine finds and no invariant violation.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct HelperFunctionTLCTests {
    @Test("TLC checks the exported helper functions and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled))
    func tlcFindsTheWarehouseStates() throws {
        typealias Machine = HelperFunctionWarehouse.Machine
        let scenario = Machine.ValidationScenario.run("Warehouse", checking: Set(Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 1_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try compiledFixture(HelperFunctionWarehouse.self, in: "HelperFunctionFixtures.swift")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "helper-function-warehouse")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }
}
