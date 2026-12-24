import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TransitiveClosureChecks {
    private typealias Module = TransitiveClosureModel

    /// The module declares no constants, so its assumptions take no configuration.
    package static let published = PortAssumptionCheck("TransitiveClosure", model: Module._modelDeclarationName,
        compilationIdentity: Module._compilationIdentity, configuration: EmptyModelConfiguration(),
        evaluate: { _ in try Module.evaluateAssumptions() })
}
