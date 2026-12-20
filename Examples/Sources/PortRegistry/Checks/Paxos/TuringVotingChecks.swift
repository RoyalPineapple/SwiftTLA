import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TuringVotingChecks {
    package typealias Run = PortCheck<TuringVotingModel.Machine>

    package static var published: Run {
        get throws {
            .init("published",
                     configuration: .init(maxBallot: 2, acceptors: [.a1, .a2, .a3], values: [.v1, .v2], quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]]),
                     checking: [.Inv, .prop_156180051387248000],
                     deadlock: nil)
        }
    }

    package static var mcVoting: Run {
        get throws {
            .init("MCVoting",
                     configuration: .init(maxBallot: 1, acceptors: [.a1, .a2, .a3], values: [.v1, .v2], quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]]),
                     checking: [.Inv, .ConsensusSpecBar],
                     deadlock: nil,
                     symmetry: "ballotSymmetry")
        }
    }

    package static var scenarios: [Run] { get throws { try [published, mcVoting] } }
}
