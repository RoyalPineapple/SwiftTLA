import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct AdmissionAndReplayTLCTests {
    @Test("TLC agrees on candidate admission, excluded claims and collision routing",
        .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func admissionPolicy(view: Bool) throws {
        let scenario = CheckRequest<SwiftTLAEngineModels.AdmissionPolicy.Machine>("admission", configuration: .init(
            usesView: view, actionPermitted: view, stateAdmitted: view, knownIdentity: view, redirected: view,
            failed: true, reached: true, stopOnViolation: true, stopOnReachability: true, generated: true,
            word64: true, requestedExact: false), checking: Set(SwiftTLAEngineModels.AdmissionPolicy.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "AdmissionPolicy", id: view ? "admission-view" : "admission-boundary",
                                 importing: ["AdmissionRules"])
    }

    @Test("TLC agrees on the two-field first-hit rule, including rejection and same-layer changes",
        .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func globalFreezePolicy(rejected: Bool) throws {
        let scenario = CheckRequest<SwiftTLAEngineModels.GlobalFreezePolicy.Machine>("freeze", configuration: .init(
            firstHits: [0, rejected ? 1 : 2], successorLevel: 2, changed: [true, true], containsGoal: [true, false]),
            checking: Set(SwiftTLAEngineModels.GlobalFreezePolicy.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "GlobalFreezePolicy", id: rejected ? "freeze-rejected" : "freeze-first-hit",
                                 importing: ["FreezeRules"])
    }

    @Test("TLC agrees on replay ordering and all early failure points", .enabled(if: pinnedTLCIsInstalled))
    func replayControl() throws {
        let scenario = CheckRequest<SwiftTLAEngineModels.ReplayControl.Machine>("replay", configuration: .init(traceCount: 3),
            checking: Set(SwiftTLAEngineModels.ReplayControl.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "ReplayControl", id: "replay-control")
    }
}
