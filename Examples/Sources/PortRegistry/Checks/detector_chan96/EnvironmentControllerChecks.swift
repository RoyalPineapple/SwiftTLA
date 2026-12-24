import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum EnvironmentControllerChecks {
    package typealias Run = PortCheck<EnvironmentControllerModel.Machine>

    /// The published EnvironmentController.cfg: N = 3, T = 1, d0 = 2, SendPoint = 2, PredictPoint = 3, DELTA = PHI = 1.
    package static let published: Run = .init("EnvironmentController",
        configuration: .init(processCount: 3, maximumFailures: 1, d0: 2, sendPoint: 2, predictPoint: 3,
                             messageDelay: 1, relativeSpeed: 1),
        checking: [.TypeOK, .StrongCompleteness, .EventuallyStrongAccuracy])

    /// Not upstream's: two processes and no crash. A crashed process never receives, so with crashes the ages of messages
    /// sent to it grow without bound; the published run did not finish in 4 hours.
    package static let small: Run = .init("EnvironmentController_small",
        configuration: .init(processCount: 2, maximumFailures: 0, d0: 2, sendPoint: 2, predictPoint: 3,
                             messageDelay: 1, relativeSpeed: 1),
        checking: [.TypeOK, .StrongCompleteness, .EventuallyStrongAccuracy])

    package static let scenarios = [published, small]
}
