import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ConsensusInOneStepChecks {
    package typealias Run = PortCheck<ConsensusInOneStepModel.Machine>

    package static let published = Run("c1cs",
        configuration: .init(processCount: 4, tolerance: 1, crashLimit: 1, values: [.v1, .v2]),
        checking: [.TypeOK, .Validity, .Agreement, .WeakAgreement, .IndStrengthens, .Termination])

    package static let scenarios = [published]
}
