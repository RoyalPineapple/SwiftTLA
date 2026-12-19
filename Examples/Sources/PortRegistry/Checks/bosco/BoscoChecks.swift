import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum BoscoChecks {
    package typealias Run = PortCheck<BoscoModel.Machine>

    package static let fourProcesses = Run("FourProcesses",
        configuration: .init(population: 4, tolerance: 1, faultyCount: 1),
        checking: [.TypeOK, .Lemma3_0, .Lemma3_1, .Lemma4_0, .Lemma4_1])

    package static let twoCorrectProcesses = Run("TwoCorrectProcesses",
        configuration: .init(population: 2, tolerance: 0, faultyCount: 0),
        checking: [.TypeOK, .Lemma3_0, .Lemma3_1, .Lemma4_0, .Lemma4_1])
}
