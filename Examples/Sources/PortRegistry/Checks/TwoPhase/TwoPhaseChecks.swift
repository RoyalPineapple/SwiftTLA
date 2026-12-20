import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TwoPhaseChecks {
    package typealias Run = PortCheck<TwoPhaseModel.Machine>

    package static let mcTwoPhase = Run("MCTwoPhase",
        checking: [.Inv])

    package static let scenarios = [mcTwoPhase]
}
