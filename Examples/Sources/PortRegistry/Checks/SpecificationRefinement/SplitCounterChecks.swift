import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SplitCounterChecks {
    package typealias Run = PortCheck<SplitCounter>
    package static let upstream = Run("Upstream", checking: [], expectingViolations: [.Refinement], deadlock: nil)
}
