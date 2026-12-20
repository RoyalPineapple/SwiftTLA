import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum HourClock2Checks {
    package typealias Run = PortCheck<HourClock2Model.Machine>

    package static let apUpstream = Run("apUpstream",
        label: "AP Upstream",
        checking: [.HCini])

    package static let scenarios = [apUpstream]
}
