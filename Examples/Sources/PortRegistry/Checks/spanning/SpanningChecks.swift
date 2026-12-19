import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SpanningChecks {
    package typealias Run = PortCheck<SpanningModel.Machine>

    package static var scenarios: [Run] {
        get throws {
            [
                .init("broadcast", configuration: .init(processes: [1, 2, 3], noParent: .none, root: 1,
                    neighbors: TotalMap([1: [2, 3], 2: [], 3: []])), checking: [.SntMsg], expectingViolations: [.TypeOK]),
                .init("TwoPeers", configuration: .init(processes: [7, 9], noParent: .none, root: 9,
                    neighbors: TotalMap([7: [9], 9: [7]])), checking: [.SntMsg, .TypeOK])
            ]
        }
    }
}
