import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum FolkloreBroadcastChecks {
    package typealias Run = PortCheck<FolkloreBroadcastModel.Machine>

    package static let apalache: Run = .init("Apalache", configuration: .init(processCount: 4, threshold: 1, faultLimit: 1),
                                            checking: [.TypeOK])
    package static let upstream = run("Upstream", processCount: 4)
    package static let threeProcesses = run("ThreeProcesses", processCount: 3)
    package static let scenarios = [apalache, upstream, threeProcesses]

    private static func run(_ name: String, processCount: Int) -> Run {
        .init(name, configuration: .init(processCount: processCount, threshold: 1, faultLimit: 1),
             checking: [.TypeOK, .UnforgLtl, .CorrLtl, .RelayLtl, .ReliableChan])
    }
}
