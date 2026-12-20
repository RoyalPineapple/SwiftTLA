import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SimpleAllocatorChecks {
    package typealias Run = PortCheck<SimpleAllocatorModel.Machine>

    package static var published: Run {
        get throws {
            .init("published",
                     label: "SimpleAllocator",
                     configuration: .init(clients: [.c1, .c2, .c3], resources: [.r1, .r2]),
                     checking: [.TypeInvariant, .ResourceMutex, .ClientsWillReturn, .ClientsWillObtain, .InfOftenSatisfied])
        }
    }
}
