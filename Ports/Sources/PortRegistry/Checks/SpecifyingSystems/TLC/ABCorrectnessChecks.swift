import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ABCorrectnessChecks {
    package typealias Run = PortCheck<ABCorrectnessModel.Machine>

    package static let upstream = Run("Upstream", configuration: .init(dataValues: [.d1, .d2]), checking: [.TypeInv])
    package static let singleValue = Run("SingleValue", configuration: .init(dataValues: [.d2]), checking: [.TypeInv])
}
