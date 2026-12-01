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
            Do(Step.takePhoto, when: phase == .live) {
                phase.set(Phase.takingPhoto)
            }
            Do(Step.photoFinished, when: phase == .takingPhoto) {
                phase.set(Phase.live)
            }

            Do(Step.record, when: phase == .live) {
                phase.set(Phase.recording)
            }
            Do(Step.stopRecording, when: phase == .recording) {
                phase.set(Phase.stopping)
            }
            Do(Step.cancelRecording, when: phase == .recording) {
                phase.set(Phase.cancelling)
            }
            Do(Step.recordingSucceeded, when: phase == .recording || phase == .stopping) {
                phase.set(Phase.live)
            }
            Do(Step.recordingFailed, when: phase == .recording || phase == .stopping) {
                phase.set(Phase.live)
            }
            Do(Step.recordingCancelled, when: phase == .cancelling) {
                phase.set(Phase.live)
            }

            Do(Step.preview, when: phase == .live) {
                phase.set(Phase.reviewing)
            }
            Do(Step.closePreview, when: phase == .reviewing) {
                phase.set(Phase.live)
            }

            Reachable("canRecord") { phase == .recording }
            let recordBeforeReady = Expect(sending: .record, from: .init(phase: .starting),
                                           toFailWith: .noMatchingSuccessor)
            Validation("cameraStart") {}.checking(only: [recordBeforeReady])
        }
    }
}
