import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum EWD998SequenceChannelChecks {
    package typealias Run = PortCheck<EWD998SequenceChannel.Machine>

    package static var upstream: Run {
        get throws {
            .init("Upstream",
                     configuration: .init(n: 3),
                     checking: [.TypeOK, .EWD998Spec],
                     deadlock: nil)
        }
    }
}
