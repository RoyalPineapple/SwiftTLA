import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum LamportDistributedMutexChecks {
    package typealias Run = PortCheck<LamportDistributedMutexModel.Machine>

    package static let upstream = run("Upstream", .init(processCount: 3, maximumClock: 6, maximumNatural: 7))
    package static let twoProcesses = run("TwoProcesses", .init(processCount: 2, maximumClock: 3, maximumNatural: 4))

    private static func run(_ name: String, _ configuration: LamportDistributedMutexModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.TypeOK, .BoundedNetwork, .Mutex])
    }
}
