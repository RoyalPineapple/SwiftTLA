import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SafraTerminationDetectionChecks {
    package typealias Run = PortCheck<SafraTerminationDetectionModel.Machine>

    package static var small: Run {
        get throws {
            .init("Small",
                     configuration: .init(n: 3),
                     checking: [.TypeOK, .TerminationDetection, .Inv],
                     deadlock: nil)
        }
    }
}
