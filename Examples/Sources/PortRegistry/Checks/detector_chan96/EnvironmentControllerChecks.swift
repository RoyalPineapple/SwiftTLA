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

    package static let scenarios = [published]
}
