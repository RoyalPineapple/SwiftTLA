import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TwoPhaseCommitChecks {
    package typealias Run = PortCheck<TwoPhaseCommitModel.Machine>

    package static let threeManagers = Run("threeManagers",
        configuration: .init(resourceManagers: [.r1, .r2, .r3]), checking: [.TPTypeOK])
    package static let singleManager = Run("SingleManager",
        configuration: .init(resourceManagers: [.r2]), checking: [.TPTypeOK])
}
