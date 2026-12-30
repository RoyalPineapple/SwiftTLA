import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct SchedulerTLCTests {
    @Test("TLC agrees with the scheduler's states and claims", .enabled(if: pinnedTLCIsInstalled))
    func agreesWithTLC() throws {
        typealias Machine = _CheckedSubject<SwiftTLAEngineModels.SchedulerSelfCheck>
        let scenario = CheckRequest<Machine>("Scheduler", configuration: .init(count: 3),
            checking: Set(Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "SelfChecks/SchedulerSelfCheck", id: "scheduler",
                                 importing: ["AdmissionRules", "Scheduler"])
    }
}
