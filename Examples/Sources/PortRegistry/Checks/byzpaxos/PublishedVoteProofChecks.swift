import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum PublishedVoteProofChecks {
    package typealias Run = PortCheck<PublishedVoteProofModel.Machine>

    package static var published: Run {
        get throws {
            .init("published",
                     configuration: .init(proposals: [.one, .two], voters: [.a1, .a2, .a3], ballots: [0, 1, 2],
                                          quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3], [.a1, .a2, .a3]]),
                     checking: [.TypeOK, .VInv1, .VInv2, .VInv3, .VInv4, .Refines],
                     deadlock: nil)
        }
    }
}
