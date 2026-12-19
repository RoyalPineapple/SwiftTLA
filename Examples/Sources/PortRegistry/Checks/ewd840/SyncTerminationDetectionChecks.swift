import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SyncTerminationDetectionChecks {
    package typealias Run = PortCheck<SyncTerminationDetectionModel.Machine>

    package static var syncTerminationDetection: Run {
        .init("SyncTerminationDetection",
                 configuration: .init(nodeCount: 7),
                 checking: [.TypeOK, .TDCorrect, .Quiescence, .Liveness])
    }

    package static var apSyncTerminationDetection: Run {
        .init("APSyncTerminationDetection", configuration: .init(nodeCount: 7), checking: [.TypeOK, .TDCorrect], behavior: .initialAndNext)
    }

    package static var scenarios: [Run] { [syncTerminationDetection, apSyncTerminationDetection] }
}
