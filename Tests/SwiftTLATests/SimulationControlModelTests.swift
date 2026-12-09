import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The model of simulation control keeps its invariants in every reachable state.
struct SimulationControlModelTests {
    @Test("Every reachable control state keeps the model's invariants",
        arguments: zip([1, 1, 2, 3, 4], [1, 3, 1, 2, 4]))
    func everyReachableControlStateKeepsTheInvariants(traceCount: Int, maximumDepth: Int) throws {
        let machine = try SimulationControl.Machine.makeMachine(
            configuration: .init(traceCount: traceCount, maximumDepth: maximumDepth))
        let report = try machine.checkReport(
            properties: Set(SimulationControl.Machine.Property.allCases), checkDeadlock: false, maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // Every way a run ends, and every result a run returns, is reachable: the model is not vacuous.
        let states = graph.transitions.keys.map(\.state)
        #expect(Set(states.map(\.outcome)) == Set(SimulationControl.Outcome.allCases))
        let returned = Set(states.filter { $0.outcome == .returned }.map(\.result))
        #expect(returned == Set(SimulationControl.TraceResult.allCases).subtracting([.none]))
        print("SimulationControl: \(traceCount) traces, depth \(maximumDepth), \(graph.transitions.count) states")
    }
}
