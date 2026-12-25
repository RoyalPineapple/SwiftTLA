import Foundation
@_spi(Checking) import SwiftTLA
import Testing
import UpstreamParity

/// The pinned TLC, run on the exported model of a dictionary that grows and shrinks one key at a time,
/// finds the states the generated machine finds.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct DictionaryKeyInsertionAndRemovalTLCTests {
    @Test("TLC checks the exported growing dictionary and finds the same number of states",
          .enabled(if: pinnedTLCIsInstalled))
    func tlcFindsTheStatesTheGeneratedMachineFinds() throws {
        let report = try GrowingDictionary.Machine.makeMachine().checkReport(
            properties: [.CountsKeys, .ValuesAreBits], checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("the generated machine did not finish without a finding:\n\(report)")
            return
        }
        // Each of three keys is absent, or maps to 0 or 1.
        #expect(graph.transitions.count == 27)

        let scenario = CheckRequest<GrowingDictionary.Machine>("GrowingDictionary", checking: [.CountsKeys, .ValuesAreBits])
        let rendered = try checkedScenario(scenario, in: "DictionaryKeyInsertionAndRemovalFixtures.swift")
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "growing-dictionary",
            checking: ["CountsKeys", "ValuesAreBits"])
        #expect(distinct == graph.transitions.count, "TLC and the generated machine disagree on the state count\n\(stdout)")
        print("GrowingDictionary: generated machine \(graph.transitions.count) states, TLC \(distinct)")
    }

    @Test("TLC agrees on dictionary insertion and replacement by subscript, including a dictionary in a record",
          .enabled(if: pinnedTLCIsInstalled))
    func dictionarySubscriptUpdates() throws {
        typealias Machine = DictionarySubscriptUpdates.Machine
        let scenario = CheckRequest<Machine>("dictionarySubscriptUpdates",
            checking: Set(Machine.Property.allCases), deadlock: nil)
        let rendered = try checkedScenario(scenario, in: "DictionaryKeyInsertionAndRemovalFixtures.swift")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let (report, _) = try expectCompleteConfiguredTLCMatch(scenario: scenario, caseID: "dictionary-subscript-updates",
            rendered: rendered, maximumStates: 10, in: directory)
        try? FileManager.default.removeItem(at: directory)
        #expect(report.states == 3)
        print("Semantic probe · dictionary-subscript-updates · TLC=completed")
    }
}
