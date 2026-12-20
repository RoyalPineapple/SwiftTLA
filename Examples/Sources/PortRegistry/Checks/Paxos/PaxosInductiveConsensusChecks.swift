import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum PaxosInductiveConsensusChecks {
    package typealias Run = PortCheck<PaxosInductiveConsensusModel.Machine>

    package static let published = Run("published", configuration: .init(values: ["a", "b", "c"]),
                                           checking: [.Inv], deadlock: nil)
    package static let newValues = Run("NewValues", configuration: .init(values: ["red", "green", "blue", "orange"]),
                                           checking: [.Inv], deadlock: nil)
}
