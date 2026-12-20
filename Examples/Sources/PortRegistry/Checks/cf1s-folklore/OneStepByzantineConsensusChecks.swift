import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum OneStepByzantineConsensusChecks {
    package typealias Run = PortCheck<OneStepByzantineConsensusModel.Machine>

    package static var upstream: Run {
        get throws {
            .init("Upstream",
                     configuration: .init(processCount: 4, faultTolerance: 1, faultCount: 1),
                     checking: [.TypeOK, .OneStep0_Ltl, .OneStep1_Ltl])
        }
    }
}
