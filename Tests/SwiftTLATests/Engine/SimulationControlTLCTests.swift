import Foundation
import SwiftTLA
@testable import SwiftTLAEngineModels
import SwiftTLACompiler
import Testing
import UpstreamParity

/// The exported model, including the randomized action observations, agrees on the finite graph with pinned TLC.
struct SimulationControlTLCTests {
    @Test("TLC and native checking agree on the exported simulation control graph",
        .enabled(if: pinnedTLCIsInstalled), arguments: [1, 2])
    func tlcFindsTheStatesOurCheckerFinds(depth: Int) throws {
        let scenario = SimulationControl.Machine.ValidationScenario.run(
            "Depth\(depth)", configuration: .init(traceCount: 1, maximumDepth: depth),
            checking: Set(SimulationControl.Machine.invariantProperties), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)

        let source = packageRoot().appendingPathComponent("Sources/EngineModels/SimulationControl.swift")
        let rendered = try CompiledModel(contentsOf: source, declarationNamed: "SimulationControl")
            .render(validation: scenario)
        let id = "simulation-control-\(depth)"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let summary = try MachineValidationEvidence.write(
            scenario: scenario, initialMachines: scenario.initialMachines(), caseID: id, maximumStates: 100_000,
            stopOnViolation: false, to: root.appendingPathComponent("machine.bin.gz"))
        try #require(summary.completion == .exhausted)
        try #require(summary.initialStates == 1)
        try #require(summary.states == graph.transitions.count)
        try #require(summary.edges > summary.states - 1)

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
        print("Semantic probe · simulation-control-\(depth) · TLC=completed")
    }
}
