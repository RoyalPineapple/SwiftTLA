import SwiftTLA
import SwiftTLAMacros

@TLAEffects
@MainActor
public protocol CameraEffects: Sendable {
    func startCapture()
    func capturePhoto()
    func showPreview(item: Int)
    func dismissPreview()
    func removeItem(item: Int)
    func startWriter(attempt: Int)
    func stopWriter(attempt: Int)
    func keepClip(attempt: Int)
    func discardClip(attempt: Int)
}

@TLAModel
public struct CameraWorkflow {
    public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
        case starting, opening, live, takingPhoto, recording, stopping, cancelling, saving, discarding, reviewing

        public static var defaultValue: Self { .starting }
        public static let finiteValues = allCases
    }

    public struct State {
        public var phase: Phase = Phase.starting
        public var previewedItem = 0
        public var currentAttempt = 0
        public var lastSavedAttempt = 0
        public var lastFailedAttempt = 0
    }

    public enum Action: Hashable, Sendable {
        public enum Outcome: String, CaseIterable, Sendable { case succeeded, failed }

        public struct ClipResult: Hashable, Sendable {
            public let attempt: Int
            public let outcome: Outcome
        }

        case start, ready, startFailed, takePhoto, photoFinished, photoFailed, record, stopRecording, cancelRecording
        case writerFinished(attempt: Int), writerFailed(attempt: Int)
        case saveCompleted(result: ClipResult), discardCompleted(result: ClipResult)
        case preview(item: Int), closePreview, deleteItem(item: Int)
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self, effects: CameraEffects.self) { state, scope, effects in
            let attemptLimit = scope.parameter(as: Int.self, in: Int.all)
            let mediaLimit = scope.parameter(as: Int.self, in: Int.all)
            let media = IntRange(1, through: mediaLimit)
            let attempts = IntRange(1, through: attemptLimit)

            Do(Action.Label.start, when: state.phase == .starting) {
                state.phase.set(Phase.opening)
                effects.startCapture()
            }
            Do(Action.Label.startFailed, when: state.phase == .opening) {
                state.phase.set(Phase.starting)
            }
            Do(Action.Label.ready, when: state.phase == .opening) {
                state.phase.set(Phase.live)
            }
            let takePhoto = Do(Action.Label.takePhoto, when: state.phase == .live) {
                state.phase.set(Phase.takingPhoto)
                effects.capturePhoto()
            }
            Do(Action.Label.photoFinished, when: state.phase == .takingPhoto) {
                state.phase.set(Phase.live)
            }

            Do(Action.Label.photoFailed, when: state.phase == .takingPhoto) {
                state.phase.set(Phase.live)
            }

            let record = Do(Action.Label.record, when: state.phase == .live && state.currentAttempt < attemptLimit) {
                state.currentAttempt.set(state.currentAttempt + 1)
                state.phase.set(Phase.recording)
                effects.startWriter(attempt: state.currentAttempt)
            }
            let stopRecording = Do(Action.Label.stopRecording, when: state.phase == .recording) {
                state.phase.set(Phase.stopping)
                effects.stopWriter(attempt: state.currentAttempt)
            }
            let cancelRecording = Do(Action.Label.cancelRecording, when: state.phase == .recording) {
                state.phase.set(Phase.cancelling)
                effects.stopWriter(attempt: state.currentAttempt)
            }
            let writerFinished = Do(Action.Label.writerFinished, over: attempts) { attempt in
                Guard(attempt == state.currentAttempt)
                Guard(state.phase == .recording || state.phase == .stopping || state.phase == .cancelling)
                If(state.phase == .cancelling) {
                    state.phase.set(Phase.discarding)
                    effects.discardClip(attempt: attempt)
                } else: {
                    state.phase.set(Phase.saving)
                    effects.keepClip(attempt: attempt)
                }
            }
            let writerFailed = Do(Action.Label.writerFailed, over: attempts) { attempt in
                Guard(attempt == state.currentAttempt)
                Guard(state.phase == .recording || state.phase == .stopping || state.phase == .cancelling)
                state.phase.set(Phase.discarding)
                effects.discardClip(attempt: attempt)
            }
            let clipResults = attempts.flatMapping { attempt in
                Set<Action.Outcome>([.succeeded, .failed]).mapping { outcome in
                    Action.ClipResult.expression(attempt: attempt, outcome: outcome)
                }
            }
            Do(Action.Label.saveCompleted, over: clipResults) { result in
                Guard(result.attempt == state.currentAttempt)
                Guard(state.phase == .saving)
                If(result.outcome == Action.Outcome.succeeded) {
                    state.lastSavedAttempt.set(result.attempt)
                } else: {
                    state.lastFailedAttempt.set(result.attempt)
                }
                state.phase.set(Phase.live)
            }
            Do(Action.Label.discardCompleted, over: clipResults) { result in
                Guard(result.attempt == state.currentAttempt)
                Guard(state.phase == .discarding)
                If(result.outcome == Action.Outcome.failed) {
                    state.lastFailedAttempt.set(result.attempt)
                }
                state.phase.set(Phase.live)
            }

            let preview = Do(Action.Label.preview, over: media) { item in
                Guard(state.phase == .live)
                state.previewedItem.set(item)
                state.phase.set(Phase.reviewing)
                effects.showPreview(item: item)
            }
            Do(Action.Label.closePreview, when: state.phase == .reviewing) {
                state.phase.set(Phase.live)
                state.previewedItem.set(0)
                effects.dismissPreview()
            }
            Do(Action.Label.deleteItem, over: media) { item in
                Guard(state.phase == .live || state.phase == .reviewing)
                If(state.previewedItem == item) {
                    state.phase.set(Phase.live)
                    state.previewedItem.set(0)
                    effects.dismissPreview()
                }
                effects.removeItem(item: item)
            }

            let busyCameraRejectsNewWork = Invariant {
                state.phase == .live || !(takePhoto.enabled || record.enabled || preview.enabled)
            }
            let recordingOffersSaveAndDiscard = Invariant {
                state.phase != .recording || (stopRecording.enabled && cancelRecording.enabled)
            }
            let stopAcceptsWriterResult = Invariant {
                state.phase != .stopping || (writerFinished.enabled && writerFailed.enabled)
            }
            let discardAcceptsWriterResult = Invariant {
                state.phase != .cancelling || (writerFinished.enabled && writerFailed.enabled)
            }
            let cancellingDiscardsTheClip = Invariant {
                state.phase != .discarding || effects.discardClip(attempt: state.currentAttempt).wasOnlyRequest
            }
            let savingRequestsTheClip = Invariant {
                state.phase != .saving || effects.keepClip(attempt: state.currentAttempt).wasOnlyRequest
            }
            let finishingReturnsToLive = Temporal(.alwaysStep(on: state.phase) { before, after in
                after == Phase.live || !(before == Phase.takingPhoto || before == Phase.saving || before == Phase.discarding)
            })

            let canTakePhoto = Reachable { state.phase == .takingPhoto }
            let canRecord = Reachable { state.phase == .recording }
            let canStop = Reachable { state.phase == .stopping }
            let canDiscard = Reachable { state.phase == .cancelling }
            let canPreview = Reachable { state.phase == .reviewing }
            let recordBeforeReady = Expect(sending: .record, from: .init(phase: .starting, previewedItem: 0, currentAttempt: 0, lastSavedAttempt: 0, lastFailedAttempt: 0),
                                           toFailWith: .noMatchingSuccessor)
            Validation("cameraStart") {
                Bind(attemptLimit, to: 2)
                Bind(mediaLimit, to: 2)
            }.checking(only: [
                busyCameraRejectsNewWork, recordingOffersSaveAndDiscard, stopAcceptsWriterResult,
                discardAcceptsWriterResult, cancellingDiscardsTheClip, savingRequestsTheClip, finishingReturnsToLive,
                canTakePhoto, canRecord, canStop, canDiscard, canPreview, recordBeforeReady
            ])
        }
    }
}

extension CameraWorkflow.Action.ClipResult {
    public init(_ outcome: CameraWorkflow.Action.Outcome, attempt: Int) {
        self.init(attempt: attempt, outcome: outcome)
    }
}
