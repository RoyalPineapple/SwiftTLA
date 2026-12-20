import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum BoulangerChecks {
    package typealias Run = PortCheck<BoulangerModel.Machine>

    package static let mcBoulanger = run("MCBoulanger", .init(processCount: 3, maximumNatural: 3))
    package static let oneProcess = run("OneProcess", .init(processCount: 1, maximumNatural: 1))

    private static func run(_ name: String, _ configuration: BoulangerModel.Configuration) -> Run {
        .init(name, configuration: configuration,
             checking: [.MutualExclusion, .TypeOK, .Inv])
    }
}
