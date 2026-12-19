import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TransactionCommitChecks {
    package typealias Run = PortCheck<TransactionCommitModel.Machine>

    package static let threeManagers = run("threeManagers", .init(resourceManagers: [.r1, .r2, .r3]))
    package static let aptCommit = run("APTCommit", .init(resourceManagers: [.ap1, .ap2, .ap3]))
    package static let oneManager = run("OneManager", .init(resourceManagers: [.r1]))
    package static let oneAPManager = run("OneAPManager", .init(resourceManagers: [.ap1]))
    package static let scenarios = [threeManagers, aptCommit, oneManager, oneAPManager]

    private static func run(_ name: String, _ configuration: TransactionCommitModel.Machine.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.TCTypeOK, .TCConsistent], deadlock: nil)
    }
}
