import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ForkOrderingChecks {
    package typealias Run = PortCheck<ForkOrdering.Machine>

    package static let standard = Run("Standard", configuration: .init(seatCount: 5),
        checking: [.TypeOK, .NoDeadlock, .NoLivelock, .NoStarvation])
    package static let animation = Run("Animation", configuration: .init(seatCount: 5), checking: [])
    package static let scenarios = [standard, animation]
}
