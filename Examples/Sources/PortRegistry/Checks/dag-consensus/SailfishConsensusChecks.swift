import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SailfishConsensusChecks {
    package typealias Run = PortCheck<SailfishConsensus.Machine>

    package static var threeNodes: Run {
        get throws {
            .init("ThreeNodes",
                     configuration: .init(schedule: [.n1, .n2, .n3]),
                     checking: [.TypeOK, .Agreement, .Liveness])
        }
    }

    package static var fourNodes: Run {
        get throws {
            .init("FourNodes",
                     configuration: .init(schedule: [.n1, .n2, .n3, .n4]),
                     checking: [.TypeOK, .Agreement, .Liveness])
        }
    }

    package static var scenarios: [Run] { get throws { try [threeNodes, fourNodes] } }
}
