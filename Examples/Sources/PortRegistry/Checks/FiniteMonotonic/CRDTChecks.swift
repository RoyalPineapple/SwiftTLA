import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum CRDTChecks {
    package typealias Run = PortCheck<FiniteCounterCRDT.Machine>

    package static let mcCRDT = Run("MCCRDT", configuration: .init(nodes: [.n1, .n2, .n3]),
                                    checking: [.TypeOK, .Safety, .Convergence])
}
