import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum APSpanTreeChecks {
    package typealias Run = PortCheck<APSpanTreeModel.Machine>

    package static let upstream = Run("Upstream",
        configuration: .init(nodes: ["n1_OF_NODE", "n2_OF_NODE", "n3_OF_NODE"], root: "n1_OF_NODE",
                             maxCardinality: 3, edges: [["n1_OF_NODE", "n2_OF_NODE"], ["n2_OF_NODE", "n3_OF_NODE"]]),
        checking: [.TypeOK], deadlock: nil)

    package static let twoNodes = Run("TwoNodes",
        configuration: .init(nodes: ["n1_OF_NODE", "n2_OF_NODE"], root: "n1_OF_NODE",
                             maxCardinality: 2, edges: [["n1_OF_NODE", "n2_OF_NODE"]]),
        checking: [.TypeOK], deadlock: nil)

    package static let newRoot = Run("NewRoot",
        configuration: .init(nodes: ["east", "west"], root: "west", maxCardinality: 2, edges: [["east", "west"]]),
        checking: [.TypeOK], deadlock: nil)

    package static let scenarios = [upstream, twoNodes, newRoot]
}
