import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct LiveExecutionTLCTests {
    @Test("TLC agrees with live execution commitment and stopping", .enabled(if: pinnedTLCIsInstalled))
    func checksCommitment() throws {
        let scenario = CheckRequest<SwiftTLAEngineModels.LiveExecution>("commitment", configuration: .init(stepLimit: 2),
            checking: Set(SwiftTLAEngineModels.LiveExecution.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "LiveExecution", id: "live-execution")
    }
}
