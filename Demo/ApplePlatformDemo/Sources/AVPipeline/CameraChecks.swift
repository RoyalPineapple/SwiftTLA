import SwiftTLA

public enum CameraChecks {
    public static let recordBeforeReady = PublicActionExpectation<CameraWorkflow.State, CameraWorkflow.Action>(
        "recordBeforeReady", sending: .record, from: .init(), toFailWith: .noMatchingSuccessor
    )

    public static let cameraStart = CameraWorkflow.Machine.ValidationScenario.run(
        "cameraStart", configuration: .init(attemptLimit: 2, mediaLimit: 2),
        checking: [.busyCameraRejectsNewWork, .recordingOffersSaveAndDiscard, .stopAcceptsWriterResult,
                   .discardAcceptsWriterResult, .cancellingDiscardsTheClip, .savingRequestsTheClip, .finishingReturnsToLive,
                   .canTakePhoto, .canRecord, .canStop, .canDiscard, .canPreview],
        expectations: [recordBeforeReady]
    )
}
