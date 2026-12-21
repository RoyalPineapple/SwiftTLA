import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ReachabilityAssumptionsChecks {
    private typealias Module = ReachabilityAssumptions

    private static func run(_ name: String, _ configuration: Module.Configuration) -> PortAssumptionCheck {
        .init(name, model: Module._modelDeclarationName, compilationIdentity: Module._compilationIdentity,
              configuration: configuration, evaluate: Module.evaluateAssumptions(configuration:))
    }

    package static let allGraphs = run("AllGraphs", .init(nodes: [.n1, .n2, .n3], samples: []))
    package static let twoNodes = run("TwoNodes", .init(nodes: [.n2, .n4], samples: []))
    // Five sampled 4×4 adjacency matrices, pinned so Swift and TLC see the same inputs.
    package static let randomGraphs: PortAssumptionCheck = {
        let nodes = Module.Node.allCases
        let samples = [0xb100, 0x053a, 0xc6b3, 0x19d7, 0x1a7a].map { bits in
            TotalMap(keys: nodes) { source in
                let row = nodes.firstIndex(of: source)! * nodes.count
                return Set(nodes.indices.filter { bits & (1 << (row + $0)) != 0 }.map { nodes[$0] })
            }
        }
        return run("RandomGraphs", .init(nodes: Set(nodes), samples: samples))
    }()
}
