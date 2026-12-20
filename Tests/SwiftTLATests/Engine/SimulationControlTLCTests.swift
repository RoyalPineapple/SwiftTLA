import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The exported model, including the randomized action observations, agrees on the finite graph and claims with pinned TLC.
struct SimulationControlTLCTests {
    @Test("TLC and native checking agree on the exported simulation control graph",
          .enabled(if: pinnedTLCIsInstalled), arguments: [1, 2])
    func tlcFindsTheStatesOurCheckerFinds(depth: Int) throws {
        typealias Machine = SwiftTLAEngineModels.SimulationControl.Machine
        let scenario = Machine.ValidationScenario.run("Depth\(depth)", configuration: .init(traceCount: 1, maximumDepth: depth),
            checking: Set(Machine.Property.allCases), deadlock: nil)
        let report = try compareEngineWithTLC(scenario, declaration: "SimulationControl", id: "simulation-control-\(depth)")
        #expect(report.initialStates == 1)
        #expect(report.edges > report.states - 1)
    }
}
