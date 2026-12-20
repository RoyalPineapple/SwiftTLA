import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum EWD998TerminationChecks {
    package typealias Run = PortCheck<EWD998TerminationModel.Machine>

    package static var asyncTerminationDetection: Run {
        .init("AsyncTerminationDetection",
                 configuration: .init(nodeCount: 4),
                 checking: [.TypeOK, .Safe, .Quiescence, .Live])
    }
}
