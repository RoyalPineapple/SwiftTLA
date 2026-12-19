import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum KVsnapChecks {
    package typealias Run = PortCheck<KVsnapModel.Machine>

    package static let mckVsnap = Run("MCKVsnap",
        checking: [.TypeOK, .SnapshotIsolation, .Termination])

    package static let scenarios = [mckVsnap]
}
