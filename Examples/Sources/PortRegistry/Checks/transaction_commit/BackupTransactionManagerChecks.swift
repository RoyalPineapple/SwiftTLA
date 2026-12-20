import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum BackupTransactionManagerChecks {
    package typealias Run = PortCheck<BackupTransactionManagerModel.Machine>

    package static let threeManagers = run("threeManagers", .init(resourceManagers: [.rm1, .rm2, .rm3], resourceManagersMayFail: true, transactionManagerMayFail: true))
    package static let oneManager = run("OneManager", .init(resourceManagers: [.rm2], resourceManagersMayFail: true, transactionManagerMayFail: true))
    package static let scenarios = [threeManagers, oneManager]

    private static func run(_ name: String, _ configuration: BackupTransactionManagerModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.TypeOK, .Consistency])
    }
}
