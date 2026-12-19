import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SchedulingAllocatorChecks {
    package typealias Run = PortCheck<SchedulingAllocatorModel.Machine>

    package static var published: Run {
        get throws {
            .init("published",
                     label: "SchedulingAllocator",
                     configuration: .init(clients: [.c1, .c2, .c3], resources: [.r1, .r2]),
                     checking: [.TypeInvariant, .ResourceMutex, .AllocatorInvariant, .ClientsWillReturn, .ClientsWillObtain, .InfOftenSatisfied])
        }
    }

    package static var refinement: Run {
        get throws {
            .init("refinement",
                     label: "AllocatorRefinement",
                     configuration: .init(clients: [.c1, .c2, .c3], resources: [.r1, .r2]),
                     checking: [.SimpleAllocator])
        }
    }

    package static var scenarios: [Run] { get throws { try [published, refinement] } }
}
