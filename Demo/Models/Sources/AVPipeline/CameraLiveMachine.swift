import SwiftTLA

// Makes the `CameraWorkflow` machine the camera app runs, with limits large enough for a session of any length.

extension CameraWorkflow.Machine {
    /// The machine the camera app runs. The app counts recording attempts and roll items for as long as it is
    /// open, so neither has a practical limit: each is the largest the model's half-open ranges allow, `Int.max - 1`.
    /// `LiveConfigurationSessionTests` runs a session on this machine.
    public static func live() throws -> CameraWorkflow.Machine {
        try makeMachine(configuration: .init(attemptLimit: .max - 1, mediaLimit: .max - 1))
    }
}
