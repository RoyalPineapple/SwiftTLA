import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum PrisonersChecks {
    package typealias Run = PortCheck<PrisonersModel.Machine>

    package static let prisoners = run("Prisoners", .init(prisoners: [.p1, .p2, .p3, .p4], designatedCounter: .p1))
    package static let twoPrisoners = run("TwoPrisoners", .init(prisoners: [.p3, .p4], designatedCounter: .p4))

    private static func run(_ name: String, _ configuration: PrisonersModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.TypeOK, .CountInvariant, .Safety, .Liveness])
    }
}
