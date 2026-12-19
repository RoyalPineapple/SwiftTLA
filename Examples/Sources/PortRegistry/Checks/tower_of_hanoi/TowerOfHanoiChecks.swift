import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TowerOfHanoiChecks {
    package typealias Run = PortCheck<TowerOfHanoiModel.Machine>

    package static var fiveDisks: Run {
        .init("FiveDisks",
             configuration: .init(diskCount: 5, pegCount: 3),
             checking: [],
             expectingViolations: [.NotSolved])
    }

    package static var fourPegs: Run {
        .init("FourPegs",
             configuration: .init(diskCount: 3, pegCount: 4),
             checking: [.Inv, .TypeOK],
             expectingViolations: [.NotSolved])
    }

    package static var scenarios: [Run] { [fiveDisks, fourPegs] }
}
