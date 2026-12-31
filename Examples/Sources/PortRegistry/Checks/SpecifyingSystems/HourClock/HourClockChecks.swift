import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum HourClockChecks {
    package typealias Run = PortCheck<HourClockModel>

    package static let upstream = Run("Upstream",
        checking: [.HCini])

    package static let scenarios = [upstream]
}
