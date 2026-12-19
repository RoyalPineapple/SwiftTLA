import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum EWD840Checks {
    package typealias Run = PortCheck<EWD840Model.Machine>

    package static var ewd840: Run {
        .init("EWD840",
                 configuration: .init(nodeCount: 3),
                 checking: [.TypeOK, .TerminationDetection, .Inv, .Liveness, .TDSpec],
                 deadlock: nil)
    }

    package static var apewd840: Run {
        .init("APEWD840",
                 configuration: .init(nodeCount: 3),
                 checking: [.TypeOK, .TerminationDetection],
                 deadlock: nil)
    }

    package static var ewd840_json: Run {
        .init("EWD840_json",
                 configuration: .init(nodeCount: 4),
                 checking: [.JsonInv],
                 deadlock: nil)
    }

    package static var scenarios: [Run] { [ewd840, apewd840, ewd840_json] }
}
