import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum DijkstraMutexChecks {
    package typealias Run = PortCheck<DijkstraMutexModel.Machine>

    private static func safety(_ name: String, _ configuration: DijkstraMutexModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.MutualExclusion])
    }

    private static func liveness(_ name: String, _ configuration: DijkstraMutexModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.MutualExclusion, .DeadlockFreedom],
             fairness: "nonCriticalMayStutter")
    }

    package static let fourProcessSafety = safety("Safety4Processors", .init(processes: [.one, .two, .three, .four]))
    package static let threeProcessLiveness = liveness("Liveness3Processors", .init(processes: [.one, .two, .three]))
    package static let twoProcessSafety = safety("Safety2Processors", .init(processes: [.one, .two]))
    package static let twoProcessLiveness = liveness("Liveness2Processors", .init(processes: [.one, .two]))
    package static let scenarios = [fourProcessSafety, threeProcessLiveness, twoProcessSafety, twoProcessLiveness]
}
