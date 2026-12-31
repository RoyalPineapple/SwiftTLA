import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum DieHardChecks {
    package typealias Run = PortCheck<DieHardModel>

    package static let upstream = Run("Upstream",
        checking: [.TypeOK],
        expectingViolations: [.NotSolved])

    package static let scenarios = [upstream]
}
