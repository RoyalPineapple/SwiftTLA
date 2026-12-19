import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SumsEvenChecks {
    private typealias Module = SumsEvenModel

    private static func run(_ name: String, _ configuration: Module.Configuration) -> PortAssumptionCheck {
        .init(name, model: Module._modelDeclarationName, compilationIdentity: Module._compilationIdentity,
              configuration: configuration, evaluate: Module.evaluateAssumptions(configuration:))
    }

    package static let published = run("MC_sums_even", .init(maximum: 1_000_000))
    package static let small = run("Small", .init(maximum: 9))
}
