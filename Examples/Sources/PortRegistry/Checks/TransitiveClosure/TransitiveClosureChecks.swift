import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TransitiveClosureChecks {
    private typealias Module = TransitiveClosureModel

    package static let published = PortAssumptionCheck("TransitiveClosure", model: Module._modelDeclarationName,
        compilationIdentity: Module._compilationIdentity, configuration: .init(), evaluate: Module.evaluateAssumptions(configuration:))
}
