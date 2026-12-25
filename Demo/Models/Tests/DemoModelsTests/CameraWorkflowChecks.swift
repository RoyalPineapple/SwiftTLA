import AVPipeline
import SwiftTLA
import SwiftTLATesting
import Testing

@Suite struct CameraWorkflowChecks {
    /// Every claim holds, the capture decisions included, and the check reaches each workflow.
    @Test func coversCaptureDecisionsAndReachesEachWorkflow() async throws {
        let report = try await #check(CameraWorkflow.self, configuration: .init(attemptLimit: 2, mediaLimit: 2),
                                      maximumStates: 256)
        #expect(report.outcome == .held)
        #expect(report.claims["finishingReturnsToLive"] == .held)
        for goal in ["canTakePhoto", "canRecord", "canStop", "canDiscard", "canPreview"] {
            #expect(report.claims[goal] == .reached, "\(goal)")
        }
    }
}
