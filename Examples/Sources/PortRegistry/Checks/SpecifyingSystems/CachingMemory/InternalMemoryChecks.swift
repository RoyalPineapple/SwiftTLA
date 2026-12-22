import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum InternalMemoryChecks {
    package typealias Run = PortCheck<InternalMemoryModel.Machine>

    package static var upstream: Run {
        get throws {
            .init("Upstream",
                     configuration: .init(processes: [.p1, .p2], addresses: [.a1, .a2, .a3], values: [.v1, .v2], noValue: .noVal),
                     checking: [.TypeInvariant],
                     fairness: "withoutFairness")
        }
    }

    package static var live: Run {
        get throws {
            .init("Live",
                     configuration: .init(processes: [.p1, .p2], addresses: [.a1, .a2, .a3], values: [.v1, .v2], noValue: .noVal),
                     checking: [.LivenessProperty, .Liveness])
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, live] } }
}
