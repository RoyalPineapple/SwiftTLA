import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TeachingSimpleRegularChecks {
    package typealias Run = PortCheck<TeachingSimpleRegularModel.Machine>

    package static let published = Run("simpleRegularValidation", label: "SimpleRegular", configuration: .init(processCount: 8), checking: [.Inv, .PCorrect, .TypeOK])

    package static let fourProcesses = Run("FourProcesses", configuration: .init(processCount: 4), checking: [.Inv, .PCorrect, .TypeOK])
}
