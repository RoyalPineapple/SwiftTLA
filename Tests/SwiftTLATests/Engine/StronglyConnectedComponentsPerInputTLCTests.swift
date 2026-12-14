import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct StronglyConnectedComponentsPerInputTLCTests {
    @Test("the generated SCC search agrees with TLC on the complete labeled graph and selected outcomes",
          .enabled(if: pinnedTLCIsInstalled))
    func comparesCycleWithOneWayExit() throws {
        typealias Machine = StronglyConnectedComponents.Machine
        // Vertices 1 and 2 reach each other. Vertex 3 is reachable from both and cannot return.
        let configuration = StronglyConnectedComponents.Configuration(successors: [[2], [1, 3], []])
        let components = try NumberedGraph(successors: [[NodeID(1)], [NodeID(0), NodeID(2)], []])
            .stronglyConnectedComponents()
        #expect((0..<components.count).map { components.members(of: $0).map(\.index) } == [[2], [0, 1]])

        let id = "scc-per-input-one-way-exit"
        let scenario = Machine.ValidationScenario.run(id, configuration: configuration,
            checking: [.edgesLeaveAFinishedComponentOnlyForEarlierOnes,
                .finishedComponentsAreStronglyConnected, .finishedRunPutsEveryStateInAComponent, .terminates],
            deadlock: nil)
        let source = packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/StronglyConnectedComponents.swift")
        let rendered = try CompiledModel(contentsOf: source, declarationNamed: "StronglyConnectedComponents")
            .render(validation: scenario)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try expectCompleteConfiguredTLCMatch(scenario: scenario, caseID: id,
            rendered: rendered, maximumStates: 128, in: directory)
    }
}
