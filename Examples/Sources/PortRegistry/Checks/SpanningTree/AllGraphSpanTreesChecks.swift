import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum AllGraphSpanTreesChecks {
    package typealias Run = PortCheck<AllGraphSpanTreesModel.Machine>

    package static let upstream = Run("Upstream",
        configuration: .init(nodes: [.n1, .n2, .n3, .n4], root: .n1, maxCardinality: 5),
        checking: [.TypeOK, .Safety, .Liveness],
        deadlock: nil)

    package static let threeNodes = Run("ThreeNodes",
        configuration: .init(nodes: [.n1, .n2, .n3], root: .n1, maxCardinality: 3),
        checking: [.TypeOK, .Safety, .Liveness],
        deadlock: nil)

    package static let fiveNodes = Run("FiveNodes",
        configuration: .init(nodes: [.n1, .n2, .n3, .n4, .n5], root: .n1, maxCardinality: 5),
        checking: [.TypeOK, .Safety, .Liveness],
        deadlock: nil)

    package static let scenarios = [upstream, threeNodes, fiveNodes]
}
