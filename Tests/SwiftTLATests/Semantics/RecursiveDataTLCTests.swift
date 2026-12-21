import Foundation
@testable import SwiftTLA
import Testing
import UpstreamParity

/// The pinned TLC, run on the export of a model that holds an `indirect enum` (tagged records, `CASE` on the tag,
/// the `RECURSIVE` TypeOK predicate), finds the trees the generated machine finds and no invariant violation.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct RecursiveDataTLCTests {
    @Test("TLC checks the exported search tree and finds the same 15 trees",
          .enabled(if: pinnedTLCIsInstalled))
    func tlcFindsTheSearchTrees() throws {
        typealias Machine = SearchTreeProbe.Machine
        let scenario = CheckRequest<Machine>("Trees", checking: Set(Machine.Property.allCases))
        let graph = try scenario.explore(maximumStates: 1_000)
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try checkedScenario(scenario, in: "RecursiveDataFixtures.swift")
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "recursive-data-search-tree")
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
        #expect(distinct == 15, "\(stdout)")
    }

    @Test("TLC checks both states of a nested payload enum", .enabled(if: pinnedTLCIsInstalled))
    func tlcChecksNestedPayloadVariant() throws {
        let scenario = CheckRequest<NestedVariantTypeOKProbe.Machine>("NestedVariantTypeOKProbe", checking: [])
        let rendered = try checkedScenario(scenario, in: "RecursiveDataFixtures.swift")
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "recursive-data-nested-payload")
        #expect(distinct == 2, "\(stdout)")
    }
}
