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

@TLAModel(effects: CameraEffects.self)
public struct CameraWorkflow {
    public enum Phase: String, CaseIterable, FiniteTLAValueDomain {
        case starting, opening, live, takingPhoto, recording, stopping, cancelling, saving, discarding, reviewing

        public static var defaultValue: Self { .starting }
        public static let finiteValues = allCases
    }

    public enum Outcome: String, CaseIterable, Sendable {
        case succeeded, failed
    }

    public struct ClipResult: Hashable, Sendable {
        public let attempt: Int
        public let outcome: Outcome
    }

    public let attemptLimit: Int
    public let mediaLimit: Int

    private(set) public var phase: Phase = .starting
    private(set) public var previewedItem = 0
    private(set) public var currentAttempt = 0
    private(set) public var lastSavedAttempt = 0
    private(set) public var lastFailedAttempt = 0

    var media: ClosedRange<Int> { 1...mediaLimit }
    var attempts: ClosedRange<Int> { 1...attemptLimit }
    var clipResults: Set<ClipResult> {
        Set(attempts.flatMap { attempt in
            [
                CameraWorkflow.ClipResult(attempt: attempt, outcome: Outcome.succeeded),
                CameraWorkflow.ClipResult(attempt: attempt, outcome: Outcome.failed)
            ]
        })
    }

    @Action("start") mutating func start() throws {
        try require(phase == .starting)
        phase = .opening
        effects.startCapture()
    }

    @Action("startFailed") mutating func startFailed() throws {
        try require(phase == .opening)
        phase = .starting
    }

    @Action("ready") mutating func ready() throws {
        try require(phase == .opening)
        phase = .live
    }

    @Action("takePhoto") mutating func takePhoto() throws {
        try require(phase == .live)
        phase = .takingPhoto
        effects.capturePhoto()
    }

    @Action("photoFinished") mutating func photoFinished() throws {
        try require(phase == .takingPhoto)
        phase = .live
    }

    @Action("photoFailed") mutating func photoFailed() throws {
        try require(phase == .takingPhoto)
        phase = .live
    }

    @Action("record") mutating func record() throws {
        try require(phase == .live && currentAttempt < attemptLimit)
        currentAttempt += 1
        phase = .recording
        effects.startWriter(attempt: currentAttempt)
    }

    @Action("stopRecording") mutating func stopRecording() throws {
        try require(phase == .recording)
        phase = .stopping
        effects.stopWriter(attempt: currentAttempt)
    }

    @Action("cancelRecording") mutating func cancelRecording() throws {
        try require(phase == .recording)
        phase = .cancelling
        effects.stopWriter(attempt: currentAttempt)
    }

    @Action("writerFinished") mutating func writerFinished(@In(\Self.attempts) attempt: Int) throws {
        try require(attempt == currentAttempt)
        try require(phase == .recording || phase == .stopping || phase == .cancelling)
        if phase == .cancelling {
            phase = .discarding
            effects.discardClip(attempt: attempt)
        } else {
            phase = .saving
            effects.keepClip(attempt: attempt)
        }
    }

    @Action("writerFailed") mutating func writerFailed(@In(\Self.attempts) attempt: Int) throws {
        try require(attempt == currentAttempt)
        try require(phase == .recording || phase == .stopping || phase == .cancelling)
        phase = .discarding
        effects.discardClip(attempt: attempt)
    }

    @Action("saveCompleted") mutating func saveCompleted(@In(\Self.clipResults) result: ClipResult) throws {
        try require(result.attempt == currentAttempt)
        try require(phase == .saving)
        if result.outcome == .succeeded {
            lastSavedAttempt = result.attempt
        } else {
            lastFailedAttempt = result.attempt
        }
        phase = .live
    }

    @Action("discardCompleted") mutating func discardCompleted(@In(\Self.clipResults) result: ClipResult) throws {
        try require(result.attempt == currentAttempt)
        try require(phase == .discarding)
        if result.outcome == .failed {
            lastFailedAttempt = result.attempt
        }
        phase = .live
    }

    @Action("preview") mutating func preview(@In(\Self.media) item: Int) throws {
        try require(phase == .live)
        previewedItem = item
        phase = .reviewing
        effects.showPreview(item: item)
    }

    @Action("closePreview") mutating func closePreview() throws {
        try require(phase == .reviewing)
        phase = .live
        previewedItem = 0
        effects.dismissPreview()
    }

    @Action("deleteItem") mutating func deleteItem(@In(\Self.media) item: Int) throws {
        try require(phase == .live || phase == .reviewing)
        if previewedItem == item {
            phase = .live
            previewedItem = 0
            effects.dismissPreview()
        }
        effects.removeItem(item: item)
    }

    @Invariant("busyCameraRejectsNewWork") var busyCameraRejectsNewWork: Bool {
        phase == .live || !(isEnabled(.action(.takePhoto)) || isEnabled(.action(.record))
            || media.contains { item in isEnabled(.action(.preview(item: item))) })
    }

    @Invariant("recordingOffersSaveAndDiscard") var recordingOffersSaveAndDiscard: Bool {
        phase != .recording || (isEnabled(.action(.stopRecording)) && isEnabled(.action(.cancelRecording)))
    }

    var acceptsBothWriterResults: Bool {
        attempts.contains { attempt in isEnabled(.action(.writerFinished(attempt: attempt))) }
            && attempts.contains { attempt in isEnabled(.action(.writerFailed(attempt: attempt))) }
    }

    @Invariant("stopAcceptsWriterResult") var stopAcceptsWriterResult: Bool {
        phase != .stopping || acceptsBothWriterResults
    }

    @Invariant("discardAcceptsWriterResult") var discardAcceptsWriterResult: Bool {
        phase != .cancelling || acceptsBothWriterResults
    }

    @Invariant("cancellingDiscardsTheClip") var cancellingDiscardsTheClip: Bool {
        phase != .discarding || effects.discardClip(attempt: currentAttempt).wasOnlyRequest
    }

    @Invariant("savingRequestsTheClip") var savingRequestsTheClip: Bool {
        phase != .saving || effects.keepClip(attempt: currentAttempt).wasOnlyRequest
    }

    @Temporal("finishingReturnsToLive") var finishingReturnsToLive: TemporalProperty {
        .alwaysStep(on: phase) { (before: Phase, after: Phase) -> Bool in
            after == Phase.live || !(before == Phase.takingPhoto || before == Phase.saving || before == Phase.discarding)
        }
    }

    @Reachable("canTakePhoto") var canTakePhoto: Bool { phase == .takingPhoto }
    @Reachable("canRecord") var canRecord: Bool { phase == .recording }
    @Reachable("canStop") var canStop: Bool { phase == .stopping }
    @Reachable("canDiscard") var canDiscard: Bool { phase == .cancelling }
    @Reachable("canPreview") var canPreview: Bool { phase == .reviewing }
}

extension CameraWorkflow.Action {
    public typealias Outcome = CameraWorkflow.Outcome
    public typealias ClipResult = CameraWorkflow.ClipResult
}

extension CameraWorkflow.ClipResult {
    public init(_ outcome: CameraWorkflow.Outcome, attempt: Int) {
        self.init(attempt: attempt, outcome: outcome)
    }
}
