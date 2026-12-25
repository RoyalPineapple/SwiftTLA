import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum PConProofChecks {
    package typealias Run = PortCheck<PConProofModel.Machine>

    package static var published: Run {
        get throws {
            .init("published",
                     configuration: .init(values: [.one, .two], acceptors: [.a1, .a2, .a3],
                                          quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3], [.a1, .a2, .a3]],
                                          ballots: [0, 1, 2]),
                     checking: [.TypeOK, .PAccInv, .P1bInv, .P1cInv, .P2aInv])
        }
    }
}
