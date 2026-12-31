import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum BarriersChecks {
    package typealias Run = PortCheck<BarriersModel>

    package static let twoProcesses = Run("TwoProcesses", configuration: .init(processCount: 2),
                                              checking: Set(BarriersModel.Property.allCases))
    package static let published = Run("published", configuration: .init(processCount: 6),
                                          checking: Set(BarriersModel.Property.allCases))
}
