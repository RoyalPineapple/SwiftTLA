import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TuringPaxosChecks {
    package typealias Run = PortCheck<TuringPaxosModel.Machine>

    package static var mcPaxos: Run {
        get throws {
            .init("MCPaxos",
                     configuration: .init(maxBallot: 1, values: [.v1], acceptors: [.a1], quorums: [[.a1]], none: .none),
                     checking: [.Inv1, .Inv2, .Inv3, .Inv4, .VotingSpecBar],
                     symmetry: "memberSymmetry")
        }
    }

    package static var tiny: Run {
        get throws {
            .init("tiny",
                     configuration: .init(maxBallot: 1, values: [.v1, .v2], acceptors: [.a1, .a2, .a3], quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]], none: .none),
                     checking: [.Inv, .prop_1560336937635612000])
        }
    }

    package static var small: Run {
        get throws {
            .init("small",
                     configuration: .init(maxBallot: 2, values: [.v1, .v2], acceptors: [.a1, .a2, .a3], quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]], none: .none),
                     checking: [.Inv, .prop_1560336937635612000])
        }
    }

    package static var scenarios: [Run] { get throws { try [mcPaxos, tiny, small] } }
}
