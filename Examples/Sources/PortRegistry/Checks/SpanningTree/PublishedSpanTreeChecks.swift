import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum PublishedSpanTreeChecks {
    package typealias Run = PortCheck<PublishedSpanTreeModel.Machine>

    package static let upstream = Run("Upstream",
        configuration: .init(nodes: [.n1, .n2, .n3, .n4, .n5], root: .n1, maxCardinality: 6, edges: [[.n1, .n2], [.n1, .n3], [.n2, .n3], [.n2, .n4], [.n3, .n4], [.n3, .n5], [.n4, .n5]]),
        checking: [.TypeOK, .Safety, .Liveness],
        deadlock: nil)

    package static let threeNodes = Run("ThreeNodes",
        configuration: .init(nodes: [.n1, .n2, .n3], root: .n1, maxCardinality: 3, edges: [[.n1, .n2], [.n2, .n3]]),
        checking: [.TypeOK, .Safety, .Liveness],
        deadlock: nil)

    // Must-fail check for Liveness (<>(~ENABLED Next)).
    // INIT/NEXT drops WF_vars(Next), so a behavior may stutter at Init. There Next is enabled:
    // for n = n2 and m = n1, dist[n1] = 0 < 1 + dist[n2] = 4, and (0 + 1)..(3 - 1) is not empty.
    package static let unfairThreeNodes = Run("UnfairThreeNodes",
        configuration: .init(nodes: [.n1, .n2, .n3], root: .n1, maxCardinality: 3, edges: [[.n1, .n2], [.n2, .n3]]),
        checking: [.TypeOK, .Safety],
        expectingViolations: [.Liveness],
        deadlock: nil,
        behavior: .initialAndNext)

    package static let scenarios = [upstream, threeNodes, unfairThreeNodes]
}
