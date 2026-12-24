import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ConsensusInOneStepChecks {
    package typealias Run = PortCheck<ConsensusInOneStepModel.Machine>

    package static let published = Run("c1cs",
        configuration: .init(processCount: 4, tolerance: 1, crashLimit: 1, values: [.v1, .v2]),
        checking: [.TypeOK, .Validity, .Agreement, .WeakAgreement, .IndStrengthens, .Termination])

    /// Not upstream's: three processes and no faults. The published run did not finish in 4 hours, so this smaller one
    /// is what is compared.
    package static let small = Run("c1cs_small",
        configuration: .init(processCount: 3, tolerance: 0, crashLimit: 0, values: [.v1, .v2]),
        checking: [.TypeOK, .Validity, .Agreement, .WeakAgreement, .IndStrengthens, .Termination])

    package static let scenarios = [published, small]
}
