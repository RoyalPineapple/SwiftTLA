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

    // The animation configuration adds an SVG alias, which renders states and changes none.
    package static var animation: Run {
        .init("Animation",
             configuration: .init(diskCount: 3, pegCount: 3),
             checking: [],
             expectingViolations: [.NotSolved],
             behavior: .initialAndNext)
    }

    package static var scenarios: [Run] { [fiveDisks, fourPegs, animation] }
}
