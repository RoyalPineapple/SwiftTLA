import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum YoYoAllGraphsChecks {
    package typealias Run = PortCheck<YoYoAllGraphsModel.Machine>

    package static let upstream = check("Upstream", .init(nodeCount: 5))
    package static let threeNodes = check("ThreeNodes", .init(nodeCount: 3))
    package static let scenarios = [upstream, threeNodes]

    private static func check(_ name: String, _ configuration: YoYoAllGraphsModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.TypeOK, .NeighborInv, .FinishIffTerminated, .Liveness], deadlock: nil)
    }
}
