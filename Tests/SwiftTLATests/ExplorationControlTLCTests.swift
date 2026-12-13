import Foundation
import SwiftTLA
@testable import SwiftTLAEngineModels
import SwiftTLANativeCompiler
import Testing
import UpstreamParity

/// The pinned TLC, run on the control model's exported TLA+, agrees on all starting snapshots and labelled transitions.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct ExplorationControlTLCTests {
    @Test("TLC and the driver agree on every initial state and labelled edge of the exported control model",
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
        let id = "exploration-control-\(budget)"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let summary = try MachineValidationEvidence.write(
            scenario: scenario, initialMachines: scenario.initialMachines(), caseID: id, maximumStates: 100_000,
            stopOnViolation: false, to: root.appendingPathComponent("machine.bin.gz"))
        try #require(summary.completion == .exhausted)
        try #require(summary.initialStates == 1)
        try #require(summary.states == graph.transitions.count)
        try #require(summary.edges > summary.states - 1, "The model must exercise edges to known targets")

        let retained = root.appendingPathComponent("control-graph")
        let (tools, pin) = try pinnedTLCToolchain()
        let bundle = try rendered.tlaBundle(checking: rendered.checkNames, checkDeadlock: false)
        let outcome = try GeneratedTLCOracle.run(
            bundle: bundle, id: id, maximumStates: 100_000, timeout: 120, tools: tools, pin: pin,
            workRoot: root, retained: retained, invocation: .finiteGraph, renderedActions: rendered.actions,
            process: TLCProcessAdapter())
        try #require(outcome == .completed)
        let difference = try ValidationEvidenceComparison.compareNativeReferenceGraph(
            caseID: id, native: root, reference: retained.appendingPathComponent("graph-events.bin.gz"),
            actions: rendered.actions, in: root)
        try #require(difference == nil)
        print("Semantic probe · exploration-budget-\(budget) · TLC=completed")
        print("ExplorationControl: budget \(budget), \(summary.states) states, \(summary.edges) edges")
    }
}
