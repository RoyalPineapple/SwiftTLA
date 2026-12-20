import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum InnerSerialChecks {
    package typealias Run = PortCheck<InnerSerialModel.Machine>

    package static var upstream: Run {
        get throws {
            .init("Upstream",
                     configuration: .init(processes: [.p1, .p2], registers: [.r1], addresses: [.a1], values: [.v1, .v2], initialWrite: .initWr, maxQueueLength: 1),
                     checking: [.DataInvariant, .AlwaysResponds])
        }
    }
}
