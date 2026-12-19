import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum AsynchInterfaceChecks {
    package typealias Run = PortCheck<AsynchInterfaceModel.Machine>

    private static func run(_ name: String, _ configuration: AsynchInterfaceModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.TypeInvariant])
    }

    package static let upstream = run("Upstream", .init(dataValues: [.d1, .d2, .d3]))
    package static let apAsynchInterface = run("APAsynchInterface", .init(dataValues: [.ap1, .ap2]))
    package static let mixedData = run("MixedData", .init(dataValues: [.d1, .ap1]))
    package static let scenarios = [upstream, apAsynchInterface, mixedData]
}
