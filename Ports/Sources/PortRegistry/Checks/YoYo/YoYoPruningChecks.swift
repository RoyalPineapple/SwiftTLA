import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum YoYoPruningChecks {
    package typealias Run = PortCheck<YoYoPruningModel.Machine>

    package static let upstream = check("Upstream", .init(nodes: [1, 2, 3, 4, 5], edges: [[1, 2], [1, 5], [3, 4], [3, 5], [4, 5]]))
    package static let threeNodes = check("ThreeNodes", .init(nodes: [2, 5, 9], edges: [[2, 5], [5, 9]]))
    package static let scenarios = [upstream, threeNodes]

    private static func check(_ name: String, _ configuration: YoYoPruningModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.TypeOK, .NeighborInv, .FinishIffTerminated, .Liveness], deadlock: nil)
    }
}
