import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct OutcomeDispatchTLCTests {
    @Test("TLC agrees on the first fault and every completed multiplicity", .enabled(if: pinnedTLCIsInstalled))
    func checksPriority() throws {
        let scenario = CheckRequest<SwiftTLAEngineModels.OutcomeDispatch.Machine>("alternatives", configuration: .init(alternatives: 3),
            checking: Set(SwiftTLAEngineModels.OutcomeDispatch.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "OutcomeDispatch", id: "outcome-dispatch")
    }
}
