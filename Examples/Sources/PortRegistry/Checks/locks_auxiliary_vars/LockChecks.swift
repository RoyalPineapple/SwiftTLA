import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum LockChecks {
    package typealias Run = PortCheck<LockModel.Machine>

    package static let twoProcess = Run("twoProcess",
        label: "Lock",
        checking: [.TypeOK, .LockInv])

    package static let scenarios = [twoProcess]
}
