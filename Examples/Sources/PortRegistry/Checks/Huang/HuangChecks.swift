import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum HuangChecks {
    package typealias Run = PortCheck<HuangModel.Machine>

    /// Huang.cfg: four workers and the leader, with deadlock checking off (a terminated system has no step).
    package static let published = Run("Huang", configuration: .init(processes: Set(HuangModel.Process.allCases), leader: .leader),
                                       checking: [.TypeOK, .Safe, .Live], deadlock: nil)
}
