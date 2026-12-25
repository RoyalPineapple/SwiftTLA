import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct SchedulerTLCTests {
    @Test("TLC agrees with the scheduler's states and claims", .enabled(if: pinnedTLCIsInstalled))
    func agreesWithTLC() throws {
        let scenario = CheckRequest<SwiftTLAEngineModels.Scheduler.Machine>("Scheduler", configuration: .init(count: 3),
            checking: Set(SwiftTLAEngineModels.Scheduler.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "Scheduler", id: "scheduler")
    }
}
