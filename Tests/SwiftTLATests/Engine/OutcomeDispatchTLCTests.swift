import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct OutcomeDispatchTLCTests {
    @Test("TLC agrees with outcome multiplicity and late failures", .enabled(if: pinnedTLCIsInstalled))
    func checksPriority() throws {
        let scenario = SwiftTLAEngineModels.OutcomeDispatch.Machine.ValidationScenario.run("alternatives", configuration: .init(alternatives: 3),
            checking: Set(SwiftTLAEngineModels.OutcomeDispatch.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "OutcomeDispatch", id: "outcome-dispatch")
    }
}
