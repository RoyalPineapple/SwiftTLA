import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum AtomicCounterChecks {
    package typealias Run = PortCheck<AtomicCounter.Machine>
    package static let upstream = Run("Upstream", checking: [], deadlock: nil)
}
