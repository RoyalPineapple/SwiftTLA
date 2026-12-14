import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The model of breadth-first exploration control keeps its invariants in every reachable state.
struct ExplorationControlModelTests {
    @Test("Every reachable control state keeps the model's invariants", arguments: [1, 2, 3, 5])
    func everyReachableControlStateKeepsTheInvariants(budget: Int) throws {
        let machine = try ExplorationControl.Machine.makeMachine(configuration: .init(budget: budget))
        let report = try machine.checkReport(
            properties: Set(ExplorationControl.Machine.Property.allCases), checkDeadlock: false, maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // Every way a run ends is reachable: the model is not vacuous.
        let outcomes = Set(graph.transitions.keys.map(\.state.outcome))
        #expect(outcomes == Set(ExplorationControl.Outcome.allCases))
        print("ExplorationControl: budget \(budget), \(graph.transitions.count) states")
    }
}
