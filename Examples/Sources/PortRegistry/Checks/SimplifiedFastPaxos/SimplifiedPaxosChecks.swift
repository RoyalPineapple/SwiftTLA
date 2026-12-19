import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SimplifiedPaxosChecks {
    package typealias Run = PortCheck<SimplifiedPaxosModel.Machine>

    package static var published: Run {
        get throws {
            .init("published",
                     configuration: .init(replicas: [.r1, .r2, .r3, .r4], values: [.v1, .v2, .v3], quorums: [[.r1, .r2, .r3], [.r1, .r2, .r4], [.r1, .r3, .r4], [.r2, .r3, .r4]]),
                     checking: [.PaxosTypeOK, .PaxosNontriviality, .PaxosConsistency])
        }
    }

    package static var symmetricSafety: Run {
        get throws {
            .init("symmetricSafety",
                     configuration: .init(replicas: [.r1, .r2, .r3, .r4], values: [.v1, .v2, .v3], quorums: [[.r1, .r2, .r3], [.r1, .r2, .r4], [.r1, .r3, .r4], [.r2, .r3, .r4]]),
                     checking: [.PaxosTypeOK, .PaxosNontriviality],
                     symmetry: "paxosSymmetry")
        }
    }

    package static var scenarios: [Run] { get throws { try [published, symmetricSafety] } }
}
