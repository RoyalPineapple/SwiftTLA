import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The pinned TLC verifies every claim and agrees on every starting snapshot and labeled transition.
struct ExplorationControlTLCTests {
    @Test("TLC and the driver agree on every initial state and labelled edge of the exported control model",
          .enabled(if: pinnedTLCIsInstalled), arguments: [1, 2, 3])
    func tlcFindsTheStatesOurCheckerFinds(budget: Int) throws {
        typealias Machine = _CheckedSubject<SwiftTLAEngineModels.ExplorationControlSelfCheck>
        let scenario = CheckRequest<Machine>("Budget\(budget)", configuration: .init(budget: budget),
            checking: Set(Machine.Property.allCases), deadlock: nil)
        let report = try compareEngineWithTLC(scenario, declaration: "SelfChecks/ExplorationControlSelfCheck",
                                              id: "exploration-control-\(budget)", importing: ["EngineGraphs", "ExplorationControl"])
        #expect(report.initialStates == 1)
        #expect(report.edges > report.states - 1, "The model must exercise edges to known targets")
    }
}
