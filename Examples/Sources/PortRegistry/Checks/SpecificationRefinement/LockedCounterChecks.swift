import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum LockedCounterChecks {
    package typealias Run = PortCheck<LockedCounter>
    package static let upstream = Run("Upstream", checking: [.Refinement, .RefinesBad], deadlock: nil)
}
