import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum LockHSChecks {
    package typealias Run = PortCheck<LockHSModel.Machine>

    package static let published = Run("published",
        label: "LockHS",
        checking: [.LockInv, .TypeOKHS, .InvHS, .Spec, .PSpec])

    package static let scenarios = [published]
}
