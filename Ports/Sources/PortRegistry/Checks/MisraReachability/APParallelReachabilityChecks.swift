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
            let nodes: Set<String> = ["n1_OF_NODE", "n2_OF_NODE", "n3_OF_NODE"]
            let neighbors = Dictionary(uniqueKeysWithValues: nodes.map { ($0, nodes.subtracting([$0])) })
            return [
                check("APParReach", .init(nodes: nodes, workers: ["p1_OF_PROC", "p2_OF_PROC"], root: "n1_OF_NODE", successors: neighbors)),
                check("DirectedPath", .init(nodes: ["start", "end"], workers: ["worker"], root: "start",
                                            successors: ["start": ["end"], "end": []]))
            ]
        }
    }
}
