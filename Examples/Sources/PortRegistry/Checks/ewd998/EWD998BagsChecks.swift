import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum EWD998BagsChecks {
    package typealias Run = PortCheck<EWD998Bags.Machine>

    package static var upstream: Run {
        get throws {
            .init("Upstream",
                     configuration: .init(n: 3),
                     checking: [.EWD998Spec])
        }
    }
}
