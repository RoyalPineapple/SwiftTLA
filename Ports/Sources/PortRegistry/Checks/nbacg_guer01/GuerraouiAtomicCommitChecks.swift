import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum GuerraouiAtomicCommitChecks {
    package typealias Run = PortCheck<GuerraouiAtomicCommitModel.Machine>

    private static func check(_ name: String, processes: Int, properties: Set<GuerraouiAtomicCommitModel.Machine.Property>) -> Run {
        .init(name, configuration: .init(processCount: processes), checking: properties)
    }

    private static let temporal: Set<GuerraouiAtomicCommitModel.Machine.Property> =
        [.TypeOK, .AgrrLtl, .AbortValidityLtl, .CommitValidityLtl, .TerminationLtl]

    package static let upstream = check("Upstream", processes: 3, properties: temporal)
    package static let ap = check("AP", processes: 3, properties: [.TypeOK])
    package static let oneProcess = check("OneProcess", processes: 1, properties: temporal)
    package static let apOneProcess = check("APOneProcess", processes: 1, properties: [.TypeOK])
    package static let scenarios = [upstream, ap, oneProcess, apOneProcess]
}
