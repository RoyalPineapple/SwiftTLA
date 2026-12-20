import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum DiningPhilosophersChecks {
    package typealias Run = PortCheck<DiningPhilosophersModel.Machine>

    private static func fair(_ name: String, seats: Int) -> Run {
        .init(name, configuration: .init(tableSize: seats), checking: [.TypeOK, .ExclusiveAccess, .NobodyStarves])
    }

    package static let fiveSeats: Run = fair("NP5", seats: 5)

    package static let safety: Run = .init("apNP5", label: "AP NP5", configuration: .init(tableSize: 5),
                    checking: [.TypeOK, .ExclusiveAccess], behavior: .initialAndNext)

    // Both fork references coincide at a table for one.
    package static let oneSeat: Run = fair("OneSeat", seats: 1)
    package static let sixSeats: Run = fair("SixSeats", seats: 6)

    // Must-fail check for NobodyStarves ([]<>(~hungry[p])), where the philosopher.hungry local replaces hungry[p].
    // INIT/NEXT drops fairness, so a behavior may stutter at Init, where every philosopher is hungry.
    package static let unfairTwoSeats: Run = .init("UnfairTwoSeats", configuration: .init(tableSize: 2),
                    checking: [.TypeOK, .ExclusiveAccess], expectingViolations: [.NobodyStarves],
                    deadlock: nil, behavior: .initialAndNext)
}
