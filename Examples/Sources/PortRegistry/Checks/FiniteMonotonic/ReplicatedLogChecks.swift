import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ReplicatedLogChecks {
    package typealias Run = PortCheck<FiniteReplicatedLog.Machine>

    /// Upstream also checks `Convergence`, under a `WriteFairSpec` with the conjunct `\A n, tx : <>[][WriteTx(n, tx)]_vars`. SwiftTLA can't state
    /// that conjunct yet, so `Convergence` is not checked here; the case lists it as not covered.
    package static let mcReplicatedLog = Run("MCReplicatedLog",
        configuration: .init(nodes: [.n1, .n2, .n3], transactions: [.tx1, .tx2]),
        checking: [.TypeOK, .Safety])
}
