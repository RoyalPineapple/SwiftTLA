import Foundation

/// A callback delegate carries the immutable ID returned when recording starts.
public struct RecordingAttempt: Sendable {
    public private(set) var id: UUID?

    public init() {}

    public mutating func begin(id: UUID = UUID()) -> UUID? {
        guard self.id == nil else { return nil }
        self.id = id
        return id
    }

    @discardableResult
    public mutating func finish(id: UUID) -> Bool {
        guard self.id == id else { return false }
        self.id = nil
        return true
    }
}

public extension CameraWorkflow {
    /// AVFoundation can deliver a valid movie after the user has asked to discard it.
    mutating func finishRecording(fileWasWritten: Bool) throws -> Action {
        let outcome: Action
        if try isEnabled(.recordingCancelled) { outcome = .recordingCancelled }
        else { outcome = fileWasWritten ? .recordingSucceeded : .recordingFailed }
        try send(outcome)
        return outcome
    }
}
