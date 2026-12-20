import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum BlockDAGAssumptionsChecks {
    private typealias Module = BlockDAGAssumptions

    private static func run(_ name: String) -> PortAssumptionCheck {
        .init(name, model: Module._modelDeclarationName, compilationIdentity: Module._compilationIdentity,
              configuration: EmptyModelConfiguration(), evaluate: { _ in try Module.evaluateAssumptions() })
    }

    package static let published = run("Upstream")
}
