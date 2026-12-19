import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum PaxosCommitChecks {
    package typealias Run = PortCheck<PaxosCommitModel.Machine>

    package static var published: Run {
        get throws {
            .init("published",
                     configuration: .init(quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]]),
                     checking: [.PCTypeOK])
        }
    }
}
