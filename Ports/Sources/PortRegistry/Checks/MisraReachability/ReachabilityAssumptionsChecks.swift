import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ReachabilityAssumptionsChecks {
    private typealias Module = ReachabilityAssumptions

    private static func run(_ name: String, _ configuration: Module.Configuration) -> PortAssumptionCheck {
        .init(name, model: Module._modelDeclarationName, compilationIdentity: Module._compilationIdentity,
              configuration: configuration, evaluate: Module.evaluateAssumptions(configuration:))
    }

    package static let allGraphs = run("AllGraphs", .init(nodes: [.n1, .n2, .n3], samples: 0))
    package static let twoNodes = run("TwoNodes", .init(nodes: [.n2, .n4], samples: 0))
    package static let randomGraphs = run("RandomGraphs", .init(nodes: [.n1, .n2, .n3, .n4], samples: 5))
}
