import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum DieHardestChecks {
    package typealias Run = PortCheck<DieHardestModel.Machine>

    package static var mcDieHardest: Run {
        get throws {
            .init("MCDieHardest",
                     configuration: .init(capacities: [TotalMap(["j1": 5, "j2": 3]), TotalMap(["j1": 5, "j2": 3, "j3": 3])], goal: 4),
                     checking: [],
                     expectingViolations: [.NotSolved],
                     checkingMode: .decisiveCounterexample)
        }
    }
}
