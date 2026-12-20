import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum EWD840AnimationChecks {
    package typealias Run = PortCheck<EWD840AnimationModel.Machine>

    package static var ewd840_anim: Run {
        .init("EWD840_anim",
                 configuration: .init(nodeCount: 9),
                 checking: [],
                 expectingViolations: [.AnimInv],
                 deadlock: nil,
                 checkingMode: .simulation(traces: 100, maximumDepth: 100))
    }
}
