import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum WriteThroughCacheChecks {
    package typealias Run = PortCheck<WriteThroughCacheModel.Machine>

    package static var upstream: Run {
        get throws {
            .init("Upstream",
                     configuration: .init(queueLimit: 1, processes: [.p1, .p2], addresses: [.a1], values: [.v1, .v2], noValue: .noVal),
                     checking: [.TypeInvariant, .Coherence, .LM_Inner_TypeInvariant, .LM_Inner_ISpec])
        }
    }
}
