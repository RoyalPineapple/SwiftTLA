import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum APParallelReachabilityChecks {
    package typealias Run = PortCheck<APParallelReachabilityModel.Machine>

    private static func check(_ name: String, _ configuration: APParallelReachabilityModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.Inv], behavior: .initialAndNext)
    }

    package static var scenarios: [Run] {
        get throws {
            let nodes: Set<APParallelReachabilityModel.Node> = [.n1, .n2, .n3]
            let neighbors = TotalMap(keys: nodes) { node in nodes.subtracting([node]) }
            return [
                check("APParReach", .init(nodes: nodes, workers: [.p1, .p2], root: .n1, successors: neighbors)),
                check("DirectedPath", .init(nodes: [.start, .end], workers: [.worker], root: .start,
                                            successors: TotalMap([.start: [.end], .end: []])))
            ]
        }
    }
}
