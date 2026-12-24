import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum APSpanTreeChecks {
    package typealias Run = PortCheck<APSpanTreeModel.Machine>

    package static let upstream = Run("Upstream",
        configuration: .init(nodes: [.n1, .n2, .n3], root: .n1,
                             maxCardinality: 3, edges: [[.n1, .n2], [.n2, .n3]]),
        checking: [.TypeOK], deadlock: nil)

    package static let twoNodes = Run("TwoNodes",
        configuration: .init(nodes: [.n1, .n2], root: .n1,
                             maxCardinality: 2, edges: [[.n1, .n2]]),
        checking: [.TypeOK], deadlock: nil)

    package static let newRoot = Run("NewRoot",
        configuration: .init(nodes: [.east, .west], root: .west, maxCardinality: 2, edges: [[.east, .west]]),
        checking: [.TypeOK], deadlock: nil)

    package static let scenarios = [upstream, twoNodes, newRoot]
}
