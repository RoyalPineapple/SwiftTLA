import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ReplicatedLogChecks {
    package typealias Run = PortCheck<FiniteReplicatedLog.Machine>

    package static let mcReplicatedLog = Run("MCReplicatedLog",
        configuration: .init(nodes: [.n1, .n2, .n3], transactions: [.tx1, .tx2]),
        checking: [.TypeOK, .Safety, .Convergence])
}
