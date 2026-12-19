import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum BarrierChecks {
    package typealias Run = PortCheck<BarrierModel.Machine>

    package static var safety: Run { run("APBarrier", processCount: 6, checking: [.TypeOK]) }
    package static var twoProcessSafety: Run { run("TwoProcessSafety", processCount: 2, checking: [.TypeOK]) }
    package static var twoProcessRelease: Run { run("TwoProcessRelease", processCount: 2, checking: [.TypeOK, .BarrierProperty]) }
    package static var release: Run { run("Barrier", processCount: 6, checking: [.TypeOK, .BarrierProperty]) }

    private static func run(_ name: String, processCount: Int, checking: Set<BarrierModel.Machine.Property>) -> Run {
        .init(name, configuration: .init(processCount: processCount), checking: checking)
    }
}
