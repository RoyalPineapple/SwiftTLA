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

    @Test("TLC agrees on zero-based indexing of annotated and inferred local array concatenations",
          .enabled(if: pinnedTLCIsInstalled))
    func localArraySubscripts() throws {
        typealias Machine = HelperArrayLocals.Machine
        let scenario = Machine.ValidationScenario.run("helperArrayLocals", checking: Set(Machine.Property.allCases), deadlock: nil)
        let rendered = try compiledFixture(HelperArrayLocals.self, in: "HelperFunctionFixtures.swift").render(validation: scenario)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let (report, _) = try expectCompleteConfiguredTLCMatch(scenario: scenario, caseID: "helper-local-array-subscripts",
            rendered: rendered, maximumStates: 10, in: directory)
        try? FileManager.default.removeItem(at: directory)
        #expect(report.states == 2)
        print("Semantic probe · helper-local-array-subscripts · TLC=completed")
    }
}
