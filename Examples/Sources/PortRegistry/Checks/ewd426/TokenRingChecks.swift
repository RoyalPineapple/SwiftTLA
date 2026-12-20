import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TokenRingChecks {
    package typealias Run = PortCheck<TokenRingModel.Machine>

    package static let sixNodes: Run = .init("sixNodes",
                    configuration: .init(nodeCount: 6, counterModulus: 6),
                    checking: [.TypeOK, .Stab],
                    deadlock: nil)

    package static let apTokenRing: Run = .init("APTokenRing", configuration: .init(nodeCount: 6, counterModulus: 6), checking: [.TypeOK])

    package static let scenarios: [Run] = [sixNodes, apTokenRing]
}
