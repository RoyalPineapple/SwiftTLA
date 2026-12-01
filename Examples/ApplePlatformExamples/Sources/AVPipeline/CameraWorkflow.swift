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

    private enum Step: String, CaseIterable {
        case start, ready, startFailed, takePhoto, photoFinished, photoFailed, record, stopRecording, cancelRecording
        case writerFinished, writerFailed, clipSaved, saveFailed, discardFinished, discardFailed, preview, closePreview, deleteItem
    }

    public static var spec: TLASpec {
        #spec(effects: CameraEffectsRequests.self) { scope, effects in
            let attemptLimit = scope.parameter(as: Int.self, in: Int.all)
            let mediaLimit = scope.parameter(as: Int.self, in: Int.all)
            let media = IntRange(1, through: mediaLimit)
            let attempts = IntRange(1, through: attemptLimit)
            let phase = scope.sharedVar(initial: Phase.starting)

            let previewedItem = scope.sharedVar(initial: 0)
            let currentAttempt = scope.sharedVar(initial: 0)
            let lastSavedAttempt = scope.sharedVar(initial: 0)
            let lastFailedAttempt = scope.sharedVar(initial: 0)

            Do(Step.start, when: phase == .starting) {
                phase.set(Phase.opening)
                effects.startCapture()
            }
            Do(Step.startFailed, when: phase == .opening) {
                phase.set(Phase.starting)
            }
            Do(Step.ready, when: phase == .opening) {
                phase.set(Phase.live)
            }
            let takePhoto = Do(Step.takePhoto, when: phase == .live) {
                phase.set(Phase.takingPhoto)
                effects.capturePhoto()
            }
            Do(Step.photoFinished, when: phase == .takingPhoto) {
                phase.set(Phase.live)
            }

            Do(Step.photoFailed, when: phase == .takingPhoto) {
                phase.set(Phase.live)
            }

            let record = Do(Step.record, when: phase == .live && currentAttempt < attemptLimit) {
                currentAttempt.set(currentAttempt + 1)
                phase.set(Phase.recording)
                effects.startWriter(attempt: currentAttempt)
            }
            let stopRecording = Do(Step.stopRecording, when: phase == .recording) {
                phase.set(Phase.stopping)
                effects.stopWriter(attempt: currentAttempt)
            }
            let cancelRecording = Do(Step.cancelRecording, when: phase == .recording) {
                phase.set(Phase.cancelling)
                effects.stopWriter(attempt: currentAttempt)
            }
            let writerFinished = Do(Step.writerFinished, over: attempts) { attempt in
                When(attempt == currentAttempt)
                When(phase == .recording || phase == .stopping || phase == .cancelling)
                If(phase == .cancelling) {
                    phase.set(Phase.discarding)
                    effects.discardClip(attempt: attempt)
                } else: {
                    phase.set(Phase.saving)
                    effects.keepClip(attempt: attempt)
                }
            }
            let writerFailed = Do(Step.writerFailed, over: attempts) { attempt in
                When(attempt == currentAttempt)
                When(phase == .recording || phase == .stopping || phase == .cancelling)
                phase.set(Phase.discarding)
                effects.discardClip(attempt: attempt)
            }
            Do(Step.clipSaved, over: attempts) { attempt in
                When(attempt == currentAttempt)
                When(phase == .saving)
                lastSavedAttempt.set(attempt)
                phase.set(Phase.live)
            }
            Do(Step.saveFailed, over: attempts) { attempt in
                When(attempt == currentAttempt)
                When(phase == .saving)
                lastFailedAttempt.set(attempt)
                phase.set(Phase.live)
            }
            Do(Step.discardFinished, over: attempts) { attempt in
                When(attempt == currentAttempt)
                When(phase == .discarding)
                phase.set(Phase.live)
            }

            Do(Step.discardFailed, over: attempts) { attempt in
                When(attempt == currentAttempt)
                When(phase == .discarding)
                lastFailedAttempt.set(attempt)
                phase.set(Phase.live)
            }

            let preview = Do(Step.preview, over: media) { item in
                When(phase == .live)
                previewedItem.set(item)
                phase.set(Phase.reviewing)
                effects.showPreview(item: item)
            }
            Do(Step.closePreview, when: phase == .reviewing) {
                phase.set(Phase.live)
                previewedItem.set(0)
                effects.dismissPreview()
            }
            Do(Step.deleteItem, over: media) { item in
                When(phase == .live || phase == .reviewing)
                If(previewedItem == item) {
                    phase.set(Phase.live)
                    previewedItem.set(0)
                    effects.dismissPreview()
                }
                effects.removeItem(item: item)
            }

            let busyCameraRejectsNewWork = Invariant {
                phase == .live || !(takePhoto.enabled || record.enabled || preview.enabled)
            }
            let recordingOffersSaveAndDiscard = Invariant {
                phase != .recording || (stopRecording.enabled && cancelRecording.enabled)
            }
            let stopAcceptsWriterResult = Invariant {
                phase != .stopping || (writerFinished.enabled && writerFailed.enabled)
            }
            let discardAcceptsWriterResult = Invariant {
                phase != .cancelling || (writerFinished.enabled && writerFailed.enabled)
            }
            let cancellingDiscardsTheClip = Invariant {
                phase != .discarding || effects.discardClip(attempt: currentAttempt).wasOnlyRequest
            }
            let savingRequestsTheClip = Invariant {
                phase != .saving || effects.keepClip(attempt: currentAttempt).wasOnlyRequest
            }
            let finishingReturnsToLive = Temporal(.alwaysStep(on: phase) { before, after in
                after == Phase.live || !(before == Phase.takingPhoto || before == Phase.saving || before == Phase.discarding)
            })

            let canTakePhoto = Reachable { phase == .takingPhoto }
            let canRecord = Reachable { phase == .recording }
            let canStop = Reachable { phase == .stopping }
            let canDiscard = Reachable { phase == .cancelling }
            let canPreview = Reachable { phase == .reviewing }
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
