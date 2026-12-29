import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct SchedulerTLCTests {
    @Test("TLC agrees with the scheduler's states and claims", .enabled(if: pinnedTLCIsInstalled))
    func agreesWithTLC() throws {
        let scenario = CheckRequest<SwiftTLAEngineModels.Scheduler>("Scheduler", configuration: .init(count: 3),
            checking: Set(SwiftTLAEngineModels.Scheduler.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "Scheduler", id: "scheduler", importing: ["AdmissionRules"])
    }
}
