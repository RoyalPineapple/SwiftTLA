import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum HDiskSynodChecks {
    package typealias Run = PortCheck<HDiskSynodModel.Machine>

    /// The published MC_HDiskSynod.cfg: three processes, two inputs, two ballots each, two disks.
    package static let published: Run = .init("MC_HDiskSynod",
        configuration: .init(processCount: 3, inputs: [.in1, .in2], ballotCountPerProcess: 2, disks: [1, 2]),
        checking: [.HInv1, .HInv2, .HInv3, .HInv4, .HInv6])

    package static let scenarios = [published]
}
