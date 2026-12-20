import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum MultiPaxosSMRChecks {
    package typealias Run = PortCheck<MultiPaxosSMRModel.Machine>

    package static var small: Run {
        get throws {
            .init("Small",
                     configuration: .init(replicas: [.s1, .s2, .s3], writes: [.w1], reads: [.r1], maxBallot: 2),
                     checking: [.TypeOK, .Linearizability],
                     symmetry: "replicaSymmetry")
        }
    }
}
