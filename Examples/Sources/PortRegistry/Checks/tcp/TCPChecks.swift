import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TCPChecks {
    package typealias Run = PortCheck<TCPModel.Machine>

    private static func check(_ name: String, peers: Set<TCPModel.Peer>) -> Run {
        .init(name, configuration: .init(peers: peers), checking: [.TypeOK, .Inv, .Prop])
    }

    package static let upstream = check("Upstream", peers: [.a, .b])
    package static let clientServer = check("ClientServer", peers: [.client, .server])
}
