import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum MajorityChecks {
    package typealias Run = PortCheck<MajorityModel.Machine>

    package static let mcMajority = run("MCMajority", maximumLength: 5)
    package static let shortBallots = run("ShortBallots", maximumLength: 2)
    package static let scenarios = [mcMajority, shortBallots]

    private static func run(_ name: String, maximumLength: Int) -> Run {
        .init(name, configuration: .init(choices: [.A, .B, .C], maximumLength: maximumLength),
             checking: [.TypeOK, .Correct, .Inv], deadlock: nil)
    }
}
