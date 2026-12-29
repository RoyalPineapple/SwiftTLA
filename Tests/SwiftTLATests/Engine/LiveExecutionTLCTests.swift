import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct LiveExecutionTLCTests {
    @Test("TLC agrees with live execution commitment and stopping", .enabled(if: pinnedTLCIsInstalled))
    func checksCommitment() throws {
        typealias Machine = SwiftTLAEngineModels.LiveExecution.Interleaving
        let scenario = CheckRequest<Machine>("commitment", configuration: .init(stepLimit: 2),
            checking: Set(Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "LiveExecution", id: "live-execution",
                                 importing: ["AdmissionRules", "Scheduler"])
    }
}
