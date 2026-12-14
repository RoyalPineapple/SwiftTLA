import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// The pinned TLC, run on the export of a model whose guard, step and invariants call recursive helper functions
/// (declared `RECURSIVE`), finds the states the generated machine finds and no invariant violation.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct RecursiveHelperTLCTests {
    @Test("TLC checks the exported recursive helpers and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled))
    func tlcFindsTheLedgerStates() throws {
        typealias Machine = RecursiveHelperLedger.Machine
        let scenario = Machine.ValidationScenario.run("Ledger", checking: Set(Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 1_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try compiledFixture(RecursiveHelperLedger.self, in: "RecursiveHelperFixtures.swift")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "recursive-helper-ledger")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
    }
}
