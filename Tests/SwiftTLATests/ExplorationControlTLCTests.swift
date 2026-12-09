import Foundation
import SwiftTLA
@testable import SwiftTLAEngineModels
import SwiftTLANativeCompiler
import Testing
import UpstreamParity

/// The pinned TLC, run on the control model's exported TLA+, finds the states our checker finds.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct ExplorationControlTLCTests {
    @Test("TLC checks the exported control model and finds the same number of states",
          .enabled(if: ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] != nil),
          arguments: [1, 2, 3])
    func tlcFindsTheStatesOurCheckerFinds(budget: Int) throws {
        let project = packageRoot()
        let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"]))
        let lock = try JSONDecoder().decode(PinnedTLCToolchain.self, from: Data(contentsOf:
            project.appendingPathComponent("Verification/FiniteGraph/toolchain.json")))
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let pin = try referencePin(from: lock, javaArchive: #require(lock.java.archives[architecture]), toolRoot: root)
        let tools = try ResolvedTLCToolchain(toolRoot: root, projectRoot: project, pin: pin)

        let scenario = ExplorationControl.Machine.ValidationScenario.run(
            "Budget\(budget)", configuration: .init(budget: budget),
            checking: Set(ExplorationControl.Machine.Property.allCases), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 100_000)
        #expect(graph.safetyViolations.isEmpty)

        let source = project.appendingPathComponent("Sources/SwiftTLAEngineModels/ExplorationControl.swift")
        let rendered = try CompiledModel(contentsOf: source, declarationNamed: "ExplorationControl")
            .render(validation: scenario)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundle = try rendered.tlaBundle(checking: rendered.checkNames, checkDeadlock: false)
        for file in bundle.files {
            try Data(file.tla.utf8).write(to: directory.appendingPathComponent(file.name + ".tla"))
        }
        try Data(bundle.cfg.utf8).write(to: directory.appendingPathComponent("model.cfg"))

        let inputs = try TLCProcessRequest.declaredBundle(
            root: directory.appendingPathComponent(bundle.root.name + ".tla"),
            configuration: directory.appendingPathComponent("model.cfg"), imports: [], dependencies: [])
        let retained = directory.appendingPathComponent("observed")
        let outcome = try GeneratedTLCOracle.run(
            bundle: inputs, id: "exploration-control-\(budget)", maximumStates: 100_000, timeout: 120,
            tools: tools, pin: pin, workRoot: directory, retained: retained,
            invocation: .propertyCheck, renderedActions: [], process: TLCProcessAdapter())
        let stdout = try String(contentsOf: retained.appendingPathComponent("logs/tlc.stdout.log"), encoding: .utf8)
        try #require(outcome == .completed, "\(stdout)")

        // TLC reports "<generated> states generated, <distinct> distinct states found".
        let marker = try #require(stdout.range(of: " distinct states found"), "\(stdout)")
        let digits = stdout[..<marker.lowerBound].reversed().prefix { $0.isNumber }.reversed()
        let distinct = try #require(Int(String(digits)), "\(stdout)")
        #expect(distinct == graph.transitions.count, "TLC and the native checker disagree on the state count\n\(stdout)")
        print("ExplorationControl: budget \(budget), native \(graph.transitions.count) states, TLC \(distinct)")
    }
}
