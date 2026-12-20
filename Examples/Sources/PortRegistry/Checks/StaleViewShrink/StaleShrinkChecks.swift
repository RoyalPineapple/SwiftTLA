import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum StaleShrinkChecks {
    package typealias Run = PortCheck<StaleShrink.Machine>

    private static func run(_ name: String, waitTicks: Int, rule: StaleShrink.Rule, losesSafety: Bool) -> Run {
        .init(name, configuration: .init(nodes: [1, 2, 3, 4], minimumHolders: 1, maximumLag: 2, waitTicks: waitTicks, rule: rule),
             checking: losesSafety ? [.TypeOK, .Progress] : [.TypeOK, .Safety, .Progress],
             expectingViolations: losesSafety ? [.Safety] : [])
    }

    package static let patient = run("StaleShrink", waitTicks: 2, rule: .patient, losesSafety: false)
    package static let patientWait = run("StaleShrinkV6Wait2x", waitTicks: 4, rule: .patient, losesSafety: false)
    package static let cascade = run("StaleShrinkV3Cascade", waitTicks: 4, rule: .tieBreak, losesSafety: true)
    package static let tooShort = run("StaleShrinkV6TooShort", waitTicks: 1, rule: .patient, losesSafety: true)
    package static let scenarios = [patient, patientWait, cascade, tooShort]
}
