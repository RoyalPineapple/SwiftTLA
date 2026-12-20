import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum PublishedHourClock2Checks {
    package typealias Run = PortCheck<PublishedHourClock2Model.Machine>

    package static let upstream = Run("Upstream",
        checking: [.HC2])

    package static let scenarios = [upstream]
}
