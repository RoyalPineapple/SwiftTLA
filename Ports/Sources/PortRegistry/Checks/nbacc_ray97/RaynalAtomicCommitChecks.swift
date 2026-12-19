import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum RaynalAtomicCommitChecks {
    package typealias Run = PortCheck<RaynalAtomicCommitModel.Machine>

    package static let upstream: Run = .init("Upstream", configuration: .init(processCount: 2), checking: [.TypeOK])
    package static let oneProcess: Run = .init("OneProcess", configuration: .init(processCount: 1), checking: [.TypeOK])
}
