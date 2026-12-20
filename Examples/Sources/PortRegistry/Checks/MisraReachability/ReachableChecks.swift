import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ReachableChecks {
    package typealias Run = PortCheck<ReachableModel.Machine>

    package static let upstream = Run("Upstream",
        configuration: .init(nodes: [.n1, .n2, .n3, .n4], start: .n1),
        checking: [.TypeOK, .Inv1, .Inv2, .Inv3, .PartialCorrectness, .Termination])

    package static let twoNodes = Run("TwoNodes",
        configuration: .init(nodes: [.n2, .n3], start: .n2),
        checking: [.TypeOK, .Inv1, .Inv2, .Inv3, .PartialCorrectness, .Termination])
}
