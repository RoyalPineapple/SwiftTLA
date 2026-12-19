import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum StonesChecks {
    private typealias Module = StonesModel

    private static func run(_ name: String, _ configuration: Module.Configuration) -> PortAssumptionCheck {
        .init(name, model: Module._modelDeclarationName, compilationIdentity: Module._compilationIdentity,
              configuration: configuration, evaluate: Module.evaluateAssumptions(configuration:))
    }

    package static let published = run("Stones", .init(totalWeight: 40, stoneCount: 4))
    package static let small = run("Small", .init(totalWeight: 4, stoneCount: 2))
}
