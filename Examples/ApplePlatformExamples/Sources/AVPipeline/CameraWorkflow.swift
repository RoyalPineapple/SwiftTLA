import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct CameraWorkflow {
    public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
        case starting, live, takingPhoto, recording, stopping, cancelling, reviewing

        public static var defaultValue: Self { .starting }
        public static let finiteValues = allCases
    }

    private enum Step: String, CaseIterable {
        case ready, takePhoto, photoFinished, record, stopRecording, cancelRecording
        case recordingSucceeded, recordingFailed, recordingCancelled, preview, closePreview
    }

    public static var spec: TLASpec {
        #spec { scope in
            let phase = scope.sharedVar(initial: Phase.starting)

            Do(Step.ready, when: phase == .starting) {
                phase.set(Phase.live)
            }
            let takePhoto = Do(Step.takePhoto, when: phase == .live) {
                phase.set(Phase.takingPhoto)
            }
            Do(Step.photoFinished, when: phase == .takingPhoto) {
                phase.set(Phase.live)
            }

            let record = Do(Step.record, when: phase == .live) {
                phase.set(Phase.recording)
            }
            let stopRecording = Do(Step.stopRecording, when: phase == .recording) {
                phase.set(Phase.stopping)
            }
            let cancelRecording = Do(Step.cancelRecording, when: phase == .recording) {
                phase.set(Phase.cancelling)
            }
            let recordingSucceeded = Do(Step.recordingSucceeded, when: phase == .recording || phase == .stopping) {
                phase.set(Phase.live)
            }
            let recordingFailed = Do(Step.recordingFailed, when: phase == .recording || phase == .stopping) {
                phase.set(Phase.live)
            }
            let recordingCancelled = Do(Step.recordingCancelled, when: phase == .cancelling) {
                phase.set(Phase.live)
            }

            let preview = Do(Step.preview, when: phase == .live) {
                phase.set(Phase.reviewing)
            }
            Do(Step.closePreview, when: phase == .reviewing) {
                phase.set(Phase.live)
            }

            let busyCameraRejectsNewWork = Invariant {
                phase == .live || !(takePhoto.enabled || record.enabled || preview.enabled)
            }
            let recordingOffersSaveAndDiscard = Invariant {
                phase != .recording || (stopRecording.enabled && cancelRecording.enabled)
            }
            let stopAcceptsWriterResult = Invariant {
                phase != .stopping || (recordingSucceeded.enabled && recordingFailed.enabled && !recordingCancelled.enabled)
            }
            let discardRejectsWriterResult = Invariant {
                phase != .cancelling || (recordingCancelled.enabled && !recordingSucceeded.enabled && !recordingFailed.enabled)
            }
            let finishingReturnsToLive = Temporal(.alwaysStep(on: phase) { before, after in
                after == Phase.live || !(before == Phase.takingPhoto || before == Phase.stopping ||
                                         before == Phase.cancelling || before == Phase.reviewing)
            })

            let canTakePhoto = Reachable { phase == .takingPhoto }
            let canRecord = Reachable { phase == .recording }
            let canStop = Reachable { phase == .stopping }
            let canDiscard = Reachable { phase == .cancelling }
            let canPreview = Reachable { phase == .reviewing }
            let recordBeforeReady = Expect(sending: .record, from: .init(phase: .starting),
                                           toFailWith: .noMatchingSuccessor)
            Validation("cameraStart") {}.checking(only: [
                busyCameraRejectsNewWork, recordingOffersSaveAndDiscard, stopAcceptsWriterResult,
                discardRejectsWriterResult, finishingReturnsToLive,
                canTakePhoto, canRecord, canStop, canDiscard, canPreview, recordBeforeReady
            ])
        }
    }
}
