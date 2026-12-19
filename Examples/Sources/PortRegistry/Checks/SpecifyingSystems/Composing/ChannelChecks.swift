import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ChannelChecks {
    package typealias Run = PortCheck<ChannelModel.Machine>

    private static func run(_ name: String, _ configuration: ChannelModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.TypeInvariant])
    }

    package static let upstream = run("Upstream", .init(dataValues: [.d1, .d2, .d3]))
    package static let apChannel = run("APChannel", .init(dataValues: [.ap1, .ap2]))
    package static let mixedData = run("MixedData", .init(dataValues: [.d1, .ap1]))
    package static let scenarios = [upstream, apChannel, mixedData]
}
