import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct CameraWorkflow {
    public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
        case starting, live, recording, stopping, playing

        public static var defaultValue: Self { .starting }
        public static let finiteValues = allCases
    }

    private enum ReadyProcess: String, FiniteTLAValueDomain { case readyEvent
        static var defaultValue: Self { .readyEvent }
        static let finiteValues: [Self] = [.readyEvent]
    }
    private enum RecordProcess: String, FiniteTLAValueDomain { case recordEvent
        static var defaultValue: Self { .recordEvent }
        static let finiteValues: [Self] = [.recordEvent]
    }
    private enum StopRecordingProcess: String, FiniteTLAValueDomain { case stopRecordingEvent
        static var defaultValue: Self { .stopRecordingEvent }
        static let finiteValues: [Self] = [.stopRecordingEvent]
    }
    private enum RecordingSucceededProcess: String, FiniteTLAValueDomain { case recordingSucceededEvent
        static var defaultValue: Self { .recordingSucceededEvent }
        static let finiteValues: [Self] = [.recordingSucceededEvent]
    }
    private enum RecordingFailedProcess: String, FiniteTLAValueDomain { case recordingFailedEvent
        static var defaultValue: Self { .recordingFailedEvent }
        static let finiteValues: [Self] = [.recordingFailedEvent]
    }
    private enum RecordingCancelledProcess: String, FiniteTLAValueDomain { case recordingCancelledEvent
        static var defaultValue: Self { .recordingCancelledEvent }
        static let finiteValues: [Self] = [.recordingCancelledEvent]
    }
    private enum PlayProcess: String, FiniteTLAValueDomain { case playEvent
        static var defaultValue: Self { .playEvent }
        static let finiteValues: [Self] = [.playEvent]
    }
    private enum LiveProcess: String, FiniteTLAValueDomain { case liveEvent
        static var defaultValue: Self { .liveEvent }
        static let finiteValues: [Self] = [.liveEvent]
    }
    private enum Step: String, CaseIterable { case ready, record, stopRecording, recordingSucceeded, recordingFailed, recordingCancelled, play, live }

    public static var spec: TLASpec {
        #spec {
            Algorithm("cameraWorkflow") { scope in
                let phase = scope.sharedVar(initial: Phase.starting)
                Each(ReadyProcess.all) { _ in
                    Do(Step.ready, when: phase == Phase.starting) { phase.set(Phase.live); Goto(Step.ready) }
                }
                Each(RecordProcess.all) { _ in
                    Do(Step.record, when: phase == Phase.live) { phase.set(Phase.recording); Goto(Step.record) }
                }
                Each(StopRecordingProcess.all) { _ in
                    Do(Step.stopRecording, when: phase == Phase.recording) { phase.set(Phase.stopping); Goto(Step.stopRecording) }
                }
                Each(RecordingSucceededProcess.all) { _ in
                    Do(Step.recordingSucceeded, when: phase == Phase.stopping) { phase.set(Phase.live); Goto(Step.recordingSucceeded) }
                }
                Each(RecordingFailedProcess.all) { _ in
                    Do(Step.recordingFailed, when: phase == Phase.recording || phase == Phase.stopping) { phase.set(Phase.live); Goto(Step.recordingFailed) }
                }
                Each(RecordingCancelledProcess.all) { _ in
                    Do(Step.recordingCancelled, when: phase == Phase.recording || phase == Phase.stopping) { phase.set(Phase.live); Goto(Step.recordingCancelled) }
                }
                Each(PlayProcess.all) { _ in
                    Do(Step.play, when: phase == Phase.live) { phase.set(Phase.playing); Goto(Step.play) }
                }
                Each(LiveProcess.all) { _ in
                    Do(Step.live, when: phase == Phase.playing) { phase.set(Phase.live); Goto(Step.live) }
                }
                Invariant("validPhase") { phase == Phase.starting || phase == Phase.live || phase == Phase.recording || phase == Phase.stopping || phase == Phase.playing }
            }
            let recordBeforeReady = Expect(sending: .record, from: .init(phase: .starting),
                                           toFailWith: .noMatchingSuccessor)
            Validation("cameraStart") {}.checking(only: [recordBeforeReady])
        }
    }
}
