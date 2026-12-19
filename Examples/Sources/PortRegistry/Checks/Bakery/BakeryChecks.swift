import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum BakeryChecks {
    package typealias Run = PortCheck<BakeryModel.Machine>

    package static let mcBakery = run("MCBakery", .init(processCount: 2, maximumNatural: 2))
    package static let oneProcess = run("OneProcess", .init(processCount: 1, maximumNatural: 1))

    private static func run(_ name: String, _ configuration: BakeryModel.Configuration) -> Run {
        .init(name, configuration: configuration,
             checking: [.MutualExclusion, .TypeOK, .Inv],
             deadlock: nil)
    }
}
