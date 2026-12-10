import Foundation
import SwiftTLA
import SwiftTLANativeCompiler
import Testing

/// The pinned TLC, run on a pair's exported TLA+, finds the states the generated pair finds.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct PairedMachineTLCTests {
    @Test("TLC checks the exported pair and finds the same number of states", .enabled(if: pinnedTLCIsInstalled))
    func tlcFindsTheStatesTheGeneratedPairFinds() throws {
        let report = try LendingDesk.Machine.makeMachine().checkReport(
            properties: Set(LendingDesk.Machine.Property.allCases), checkDeadlock: false, maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("the generated pair did not finish without a finding:\n\(report)")
            return
        }

        let rendered = try compiledFixture(LendingDesk.self, in: "PairedMachineCheckingFixtures.swift").render()
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "lending-desk-pair")
        #expect(distinct == graph.transitions.count, "TLC and the generated pair disagree on the state count\n\(stdout)")
        print("LendingDesk pair: generated \(graph.transitions.count) states, TLC \(distinct)")
    }
}
