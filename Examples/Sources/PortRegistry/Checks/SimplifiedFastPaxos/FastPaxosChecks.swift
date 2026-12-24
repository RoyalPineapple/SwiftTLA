import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum FastPaxosChecks {
    package typealias Run = PortCheck<FastPaxosModel.Machine>

    private static let majorities: Set<Set<FastPaxosModel.Replica>> = [[.r1, .r2, .r3], [.r1, .r2, .r4], [.r1, .r3, .r4], [.r2, .r3, .r4]]
    private static let configuration = FastPaxosModel.Configuration(
        replicas: [.r1, .r2, .r3, .r4], values: [.v1, .v2, .v3], ballots: [0, 1, 2, 3, 4], fastBallots: [1, 3],
        quorums: majorities, fastQuorums: majorities)

    package static var published: Run {
        get throws {
            .init("FastPaxos", configuration: configuration,
                  checking: [.FastTypeOK, .FastNontriviality, .PaxosConsistency])
        }
    }

    /// The published configuration's `SYMMETRY PaxosSymmetry`, for the safety claims only.
    package static var symmetricSafety: Run {
        get throws {
            .init("symmetricSafety", configuration: configuration,
                  checking: [.FastTypeOK, .FastNontriviality], symmetry: "paxosSymmetry")
        }
    }

    package static var scenarios: [Run] { get throws { try [published, symmetricSafety] } }
}
