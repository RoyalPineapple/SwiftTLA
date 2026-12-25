import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum AllocatorImplementationChecks {
    package typealias Run = PortCheck<AllocatorImplementationModel.Machine>

    package static var upstream: Run {
        get throws {
            .init("Upstream",
                     configuration: .init(clients: [.c1, .c2, .c3], resources: [.r1, .r2]),
                     checking: [.TypeInvariant, .ResourceMutex, .Invariant, .SchedAllocator])
        }
    }
}
