import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum CarTalkPuzzleChecks {
    private typealias Module = CarTalkPuzzleModel

    private static func run(_ name: String, _ configuration: Module.Configuration) -> PortAssumptionCheck {
        .init(name, model: Module._modelDeclarationName, compilationIdentity: Module._compilationIdentity,
              configuration: configuration, evaluate: Module.evaluateAssumptions(configuration:))
    }

    package static let arithmetic = run("Arithmetic", .init(totalWeight: 40, pieceCount: 4, findSolutions: false))

    package static let allSolutions = run("AllSolutions", .init(totalWeight: 15, pieceCount: 4, findSolutions: true))

    package static let fivePieceSolutions = run("FivePieceSolutions", .init(totalWeight: 121, pieceCount: 5, findSolutions: true))
}
