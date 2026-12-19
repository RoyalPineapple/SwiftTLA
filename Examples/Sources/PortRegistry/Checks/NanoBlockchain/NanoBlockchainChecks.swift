import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum NanoBlockchainChecks {
    package typealias Run = PortCheck<NanoBlockchainModel.Machine>

    private static func run(_ name: String, _ configuration: NanoBlockchainModel.Machine.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.TypeInvariant, .SafetyInvariant], view: "ledgerAndMessages")
    }
    package static var small: Run { get throws { run("Small", .init(hash: [.h1, .h2, .h3])) } }
    package static var medium: Run { get throws { run("Medium", .init(hash: [.h1, .h2, .h3, .h4])) } }
    package static var large: Run { get throws { run("Large", .init(hash: [.h1, .h2, .h3, .h4, .h5])) } }
}
