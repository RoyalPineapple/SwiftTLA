import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum DistributedReplicatedLogChecks {
    package typealias Run = PortCheck<DistributedReplicatedLogModel.Machine>

    // Upstream's result is a liveness failure: followers may copy only part of the missing suffix, so two logs
    // need not become equal again and again.
    package static let mcDistributedReplicatedLog = Run("MCDistributedReplicatedLog",
        configuration: .init(servers: [.n1, .n2, .n3], values: [.v], lag: 3),
        checking: [.TypeOK, .BoundedLag, .InSync], expectingViolations: [.InSync], view: "dropCommonPrefix")
}
