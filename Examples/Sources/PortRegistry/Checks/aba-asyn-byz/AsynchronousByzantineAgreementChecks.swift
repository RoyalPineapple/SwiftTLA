import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum AsynchronousByzantineAgreementChecks {
    package typealias Run = PortCheck<AsynchronousByzantineAgreementModel.Machine>

    package static let published = Run("aba_asyn_byz",
        configuration: .init(processCount: 4, tolerance: 1, faultLimit: 1),
        checking: [.TypeOK, .Unforg_Ltl, .Corr_Ltl, .Agreement_Ltl])

    package static let scenarios = [published]
}
