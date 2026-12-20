import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SlidingPuzzlesChecks {
    package typealias Run = PortCheck<SlidingPuzzlesModel.Machine>

    package static let upstream = Run("Upstream",
        checking: [.TypeOK],
        expectingViolations: [.KlotskiGoal],
        behavior: .initialAndNext)

    package static let scenarios = [upstream]
}
