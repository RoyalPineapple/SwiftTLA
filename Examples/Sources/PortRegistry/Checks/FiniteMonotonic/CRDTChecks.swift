import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum CRDTChecks {
    package typealias Run = PortCheck<FiniteCounterCRDT.Machine>

    /// Upstream also checks `Convergence`, under a `FairSpec` with the conjunct `<>[][\E n, o : Gossip(n, o)]_vars`. SwiftTLA can't state
    /// that conjunct yet, so `Convergence` is not checked here; the case lists it as not covered.
    package static let mcCRDT = Run("MCCRDT", configuration: .init(nodes: [.n1, .n2, .n3]),
                                    checking: [.TypeOK, .Safety])
}
