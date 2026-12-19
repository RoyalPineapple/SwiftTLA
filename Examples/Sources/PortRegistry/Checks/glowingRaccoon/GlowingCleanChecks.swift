import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum GlowingCleanChecks {
    package typealias Run = PortCheck<GlowingCleanModel.Machine>

    package static let upstream = publishedChecks("Upstream", .init(initialDNA: 5, initialPrimer: 5))
    package static let upstreamSmallStock = publishedChecks("UpstreamSmallStock", .init(initialDNA: 1, initialPrimer: 2))

    private static func publishedChecks(_ name: String, _ stock: GlowingCleanModel.Machine.Configuration) -> Run {
        .init(name, configuration: stock, checking: [.TypeOK, .primerPositive, .preservationInvariant, .preservationProperty])
    }

    package static let aPclean = apChecks("APclean", .init(initialDNA: 5, initialPrimer: 5))
    package static let aPcleanSmallStock = apChecks("APcleanSmallStock", .init(initialDNA: 1, initialPrimer: 2))

    private static func apChecks(_ name: String, _ stock: GlowingCleanModel.Machine.Configuration) -> Run {
        .init(name, configuration: stock, checking: [.TypeOK, .primerPositive, .preservationInvariant])
    }

    package static let scenarios = [upstream, upstreamSmallStock, aPclean, aPcleanSmallStock]
}
