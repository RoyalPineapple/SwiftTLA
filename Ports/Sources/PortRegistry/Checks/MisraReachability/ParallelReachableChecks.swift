import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ParallelReachableChecks {
    package typealias Run = PortCheck<ParallelReachableModel.Machine>

    package static let upstream = Run("Upstream",
        configuration: .init(nodes: [.n1, .n2, .n3, .n4], start: .n1, workers: [.p1, .p2]),
        checking: [.Inv, .Refines])

    package static let twoNodes = Run("TwoNodes",
        configuration: .init(nodes: [.n2, .n3], start: .n2, workers: [.p2]),
        checking: [.Inv, .Refines])
}
