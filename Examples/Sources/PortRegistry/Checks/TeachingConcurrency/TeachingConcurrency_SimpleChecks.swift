import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TeachingSimpleChecks {
    package typealias Run = PortCheck<TeachingSimpleModel.Machine>

    package static let published = Run("simpleValidation", label: "Simple", configuration: .init(processCount: 5), checking: [.Inv, .PCorrect, .TypeOK])

    package static let threeProcesses = Run("ThreeProcesses", configuration: .init(processCount: 3), checking: [.Inv, .PCorrect, .TypeOK])
}
