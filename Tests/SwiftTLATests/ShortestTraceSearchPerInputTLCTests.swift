import Foundation
import SwiftTLA
@testable import SwiftTLAEngineModels
import SwiftTLACompiler
import Testing
import UpstreamParity

struct ShortestTraceSearchPerInputTLCTests {
    private typealias Machine = SwiftTLAEngineModels.ShortestTraceSearch.Machine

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
        let source = packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/ShortestTraceSearch.swift")
        let compiler = try CompiledModel(contentsOf: source, declarationNamed: "ShortestTraceSearch")
        let rendered = try compiler.render(validation: scenario)

        var machine = try Machine.makeMachine(configuration: configuration)
        let steps = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        try #require(steps < configuration.stepBound)
        try #require(try machine.enabledActions() == [.Terminating])
        let final = machine.state
        #expect(final.found == !input.trace.isEmpty)
        #expect(final.trace == input.trace)
        #expect(final.traceEdges == input.traceEdges)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let maximumStates = 128
        let (swiftReport, oracle) = try expectCompleteConfiguredTLCMatch(scenario: scenario, caseID: id,
            rendered: rendered, maximumStates: maximumStates, in: directory)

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
