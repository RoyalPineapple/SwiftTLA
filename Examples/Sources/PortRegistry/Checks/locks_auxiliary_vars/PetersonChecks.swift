import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum PetersonChecks {
    package typealias Run = PortCheck<PetersonModel.Machine>

    package static let safety = Run("safety",
        label: "PetersonSafety",
        checking: [.TypeOK, .Inv])

    package static let published = Run("published",
        label: "Peterson",
        checking: [.TypeOK, .Inv, .LSpec])

    package static let scenarios = [safety, published]
}
