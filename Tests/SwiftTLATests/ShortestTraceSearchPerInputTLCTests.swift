import Foundation
import SwiftTLA
@testable import SwiftTLAEngineModels
import SwiftTLANativeCompiler
import Testing
import UpstreamParity

struct ShortestTraceSearchPerInputTLCTests {
    private typealias Machine = ShortestTraceSearch.Machine

    private struct Input {
        let name: String
        let graph: NumberedGraph
        let goal: Int?
        // The returned arrays use the machine's one-based numbering and zero for the initial edge.
        let trace: [Int]
        let traceEdges: [Int]
    }

    private static let inputs: [Input] = [
        .init(name: "first-root", graph: .init(successors: [[2], [2], []], initial: [0, 1]),
            goal: 2, trace: [1, 3], traceEdges: [0, 1]),
        .init(name: "reversed-roots", graph: .init(successors: [[2], [2], []], initial: [1, 0]),
            goal: 2, trace: [2, 3], traceEdges: [0, 2]),
        .init(name: "unreachable", graph: .init(successors: [[0, 1], [0], []], initial: [0]),
            goal: 2, trace: [], traceEdges: []),
        .init(name: "empty", graph: .init(successors: [], initial: []), goal: nil, trace: [], traceEdges: [])
    ]

    @Test("each configured search has the same initial states, labeled transitions and selected outcomes in Swift and TLC",
          .enabled(if: pinnedTLCIsInstalled), arguments: inputs.indices)
    func comparesOneSearchInput(index: Int) throws {
        let input = Self.inputs[index]
        let id = "shortest-trace-per-input-\(input.name)"
        let configuration = input.graph.configuration(goal: input.goal)
        let checks: Set<Machine.Property> = [
            .levelIsOneMoreThanTheLevelOfTheStateFoundFrom,
            .finishedSearchWithoutTheGoalVisitedEveryReachableState,
            .finishedTraceReachesAnInitialState,
            .terminates
        ]
        let scenario = Machine.ValidationScenario.run(id, configuration: configuration, checking: checks, deadlock: nil)
        let project = packageRoot()
        let source = project.appendingPathComponent("Sources/SwiftTLAEngineModels/ShortestTraceSearch.swift")
        let compiler = try CompiledModel(contentsOf: source, declarationNamed: "ShortestTraceSearch")
        let rendered = try compiler.render(validation: scenario)

        let final = try ShortestTraceSearch.run(configuration)
        #expect(final.found == !input.trace.isEmpty)
        #expect(final.trace == input.trace)
        #expect(final.traceEdges == input.traceEdges)

        let toolRoot = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"]))
        let toolchain = try JSONDecoder().decode(PinnedTLCToolchain.self, from: Data(contentsOf:
            project.appendingPathComponent("Verification/FiniteGraph/toolchain.json")))
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let pin = try referencePin(from: toolchain, javaArchive: #require(toolchain.java.archives[architecture]), toolRoot: toolRoot)
        let tools = try ResolvedTLCToolchain(toolRoot: toolRoot, projectRoot: project, pin: pin)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let native = directory.appendingPathComponent("swift")
        let oracle = directory.appendingPathComponent("tlc")
        let maximumStates = 128
        let swiftReport = try NativeValidationRunner.run(scenario: scenario, caseID: id, rendered: rendered,
            maximumStates: maximumStates, to: native)
        let tlcReport = try GeneratedTLCOracle.capture(scenario: scenario, id: id, rendered: rendered,
            maximumStates: maximumStates, timeout: 120, tools: tools, pin: pin, to: oracle)
        let comparison = try ScenarioEvidenceComparison.compare(scenario: scenario, caseID: id,
            native: native, oracle: oracle, rendered: rendered, to: directory.appendingPathComponent("comparison"))
        try #require(swiftReport.graphComplete && tlcReport.graphComplete && comparison.graphCompared)
        try #require(comparison.result == "exact", "\(id): \(comparison.difference ?? "no difference recorded")")
        #expect(Set(comparison.properties.keys) == rendered.checkNames)
        #expect(comparison.properties.count == checks.count)
        #expect(comparison.properties.values.allSatisfy { $0 == .satisfied })

        if index == 0 {
            // Both inputs have the same roots, goal, counts and verdicts. Swapping the two
            // native graphs preserves their union. Keep the case metadata fixed when crossing them.
            let other = Self.inputs[1]
            let crossed = Machine.ValidationScenario.run(id, configuration: other.graph.configuration(goal: other.goal),
                checking: checks, deadlock: nil)
            let crossedNative = directory.appendingPathComponent("crossed-swift")
            let crossedReport = try NativeValidationRunner.run(scenario: crossed, caseID: id,
                rendered: compiler.render(validation: crossed), maximumStates: maximumStates, to: crossedNative)
            try #require(crossedReport.graphComplete && crossedReport.states == swiftReport.states
                && crossedReport.initialStates == swiftReport.initialStates && crossedReport.edges == swiftReport.edges)
            #expect(crossedReport.properties == swiftReport.properties)
            let rejected = try ScenarioEvidenceComparison.compare(scenario: scenario, caseID: id,
                native: crossedNative, oracle: oracle, rendered: rendered, to: directory.appendingPathComponent("crossed"))
            #expect(rejected.graphCompared && rejected.result == "different")
            #expect(rejected.difference == "complete state set")
        }
    }
}
