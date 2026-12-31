import SwiftTLA
import SwiftTLAMacros

// The camera's recording workflow as a SwiftTLA model. The app sends user and AVFoundation events as actions;
// its outputs ask the adapter to start capture, take a photo, or keep or discard a clip.

@TLAModel
public struct CameraWorkflow {
    @Outputs
    public enum Output: Hashable, Sendable {
        case startCapture, capturePhoto, dismissPreview
        case showPreview(item: Int)
        case removeItem(item: Int)
        case startWriter(attempt: Int)
        case stopWriter(attempt: Int)
        case keepClip(attempt: Int)
        case discardClip(attempt: Int)
    }

    public enum Phase: String, CaseIterable, Sendable {
        case starting, opening, live, takingPhoto, recording, stopping, cancelling, saving, discarding, reviewing
    }

    public enum Outcome: String, CaseIterable, Sendable {
        case succeeded, failed
    }

    public let attemptLimit: Int
    public let mediaLimit: Int

    private(set) public var phase: Phase = .starting
    private(set) public var previewedItem = 0
    private(set) public var currentAttempt = 0
    /// What the app shows after a save or discard. 0 means no attempt yet.
    private(set) public var lastSavedAttempt = 0
    private(set) public var lastFailedAttempt = 0

    // Items and attempts are numbered from 1. A limit of 0 means there are none.
    var media: Range<Int> { 1..<mediaLimit + 1 }
    var attempts: Range<Int> { 1..<attemptLimit + 1 }

    @Action mutating func start() throws {
        try #when(phase == .starting, "The camera has already started")
        phase = .opening
        outputs.startCapture()
    }

    @Action mutating func startFailed() throws {
        try #when(phase == .opening, "The camera is not opening")
        phase = .starting
    }

    @Action mutating func ready() throws {
        try #when(phase == .opening, "The camera is not opening")
        phase = .live
    }

    @Action mutating func takePhoto() throws {
        try #when(phase == .live, "The camera is busy")
        phase = .takingPhoto
        outputs.capturePhoto()
    }

    /// The app reports either result of a photo. Both return the camera to live.
    @Action mutating func photoFinished() throws {
        try #when(phase == .takingPhoto, "No photo is being taken")
        phase = .live
    }

    @Action mutating func photoFailed() throws {
        try #when(phase == .takingPhoto, "No photo is being taken")
        phase = .live
    }

    @Action mutating func record() throws {
        try #when(phase == .live && currentAttempt < attemptLimit, "The camera is busy or out of recording attempts")
        currentAttempt += 1
        phase = .recording
        outputs.startWriter(attempt: currentAttempt)
    }

    @Action mutating func stopRecording() throws {
        try #when(phase == .recording, "Not recording")
        phase = .stopping
        outputs.stopWriter(attempt: currentAttempt)
    }

    @Action mutating func cancelRecording() throws {
        try #when(phase == .recording, "Not recording")
        phase = .cancelling
        outputs.stopWriter(attempt: currentAttempt)
    }

    /// The writer can also finish while still recording, for example at a time or size limit. Then the clip is kept.
    @Action mutating func writerFinished(@SwiftTLA.In(\Self.attempts) attempt: Int) throws {
        try #when(attempt == currentAttempt, "This is not the current recording")
        try #when(phase == .recording || phase == .stopping || phase == .cancelling, "No recording is being written")
        if phase == .cancelling {
            phase = .discarding
            outputs.discardClip(attempt: attempt)
        } else {
            phase = .saving
            outputs.keepClip(attempt: attempt)
        }
    }

    @Action mutating func writerFailed(@SwiftTLA.In(\Self.attempts) attempt: Int) throws {
        try #when(attempt == currentAttempt, "This is not the current recording")
        try #when(phase == .recording || phase == .stopping || phase == .cancelling, "No recording is being written")
        phase = .discarding
        outputs.discardClip(attempt: attempt)
    }

    @Action mutating func saveCompleted(@SwiftTLA.In(\Self.attempts) attempt: Int, outcome: Outcome) throws {
        try #when(attempt == currentAttempt, "This is not the current recording")
        try #when(phase == .saving, "Nothing is being saved")
        if outcome == .succeeded {
            lastSavedAttempt = attempt
        } else {
            lastFailedAttempt = attempt
        }
        phase = .live
    }

    @Action mutating func discardCompleted(@SwiftTLA.In(\Self.attempts) attempt: Int, outcome: Outcome) throws {
        try #when(attempt == currentAttempt, "This is not the current recording")
        try #when(phase == .discarding, "Nothing is being discarded")
        if outcome == .failed {
            lastFailedAttempt = attempt
        }
        phase = .live
    }

    @Action mutating func preview(@SwiftTLA.In(\Self.media) item: Int) throws {
        try #when(phase == .live, "The camera is busy")
        previewedItem = item
        phase = .reviewing
        outputs.showPreview(item: item)
    }

    @Action mutating func closePreview() throws {
        try #when(phase == .reviewing, "No preview is open")
        phase = .live
        previewedItem = 0
        outputs.dismissPreview()
    }

    @Action mutating func deleteItem(@SwiftTLA.In(\Self.media) item: Int) throws {
        try #when(phase == .live || phase == .reviewing, "The camera is busy")
        if previewedItem == item {
            phase = .live
            previewedItem = 0
            outputs.dismissPreview()
        }
        outputs.removeItem(item: item)
    }

    @Invariant var busyCameraRejectsNewWork: Bool {
        phase == .live || !(isEnabled(.action(.takePhoto)) || isEnabled(.action(.record))
            || media.contains { item in isEnabled(.action(.preview(item: item))) })
    }

    @Invariant var recordingOffersStopAndCancel: Bool {
        phase != .recording || (isEnabled(.action(.stopRecording)) && isEnabled(.action(.cancelRecording)))
    }

    var acceptsBothWriterResults: Bool {
        attempts.contains { attempt in isEnabled(.action(.writerFinished(attempt: attempt))) }
            && attempts.contains { attempt in isEnabled(.action(.writerFailed(attempt: attempt))) }
    }

    @Invariant var stopAcceptsWriterResult: Bool {
        phase != .stopping || acceptsBothWriterResults
    }

    @Invariant var cancelAcceptsWriterResult: Bool {
        phase != .cancelling || acceptsBothWriterResults
    }

    @Invariant var discardingDiscardsTheClip: Bool {
        phase != .discarding || lastOutputs == [.discardClip(attempt: currentAttempt)]
    }

    @Invariant var savingRequestsTheClip: Bool {
        phase != .saving || lastOutputs == [.keepClip(attempt: currentAttempt)]
    }

    @Temporal var finishingReturnsToLive: TemporalProperty {
        .alwaysStep(on: phase) { (before: Phase, after: Phase) -> Bool in
            after == Phase.live || !(before == Phase.takingPhoto || before == Phase.saving || before == Phase.discarding)
        }
    }

    @Reachable var canTakePhoto: Bool { phase == .takingPhoto }
    @Reachable var canRecord: Bool { phase == .recording }
    @Reachable var canStop: Bool { phase == .stopping }
    @Reachable var canDiscard: Bool { phase == .cancelling }
    @Reachable var canPreview: Bool { phase == .reviewing }
}

extension CameraWorkflow.Action {
    public typealias Outcome = CameraWorkflow.Outcome
}
