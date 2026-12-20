import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum GlowingStagesChecks {
    package typealias Run = PortCheck<GlowingStagesModel.Machine>

    package static let upstream = publishedChecks("Upstream", .init(initialDNA: 5, initialPrimer: 5))
    package static let upstreamSmallStock = publishedChecks("UpstreamSmallStock", .init(initialDNA: 1, initialPrimer: 2))

    private static func publishedChecks(_ name: String, _ stock: GlowingStagesModel.Configuration) -> Run {
        .init(name, configuration: stock, checking: [.TypeOK, .primerDepleted, .cleanSpec], deadlock: nil)
    }

    package static let aPstages = apChecks("APstages", .init(initialDNA: 5, initialPrimer: 5))
    package static let aPstagesSmallStock = apChecks("APstagesSmallStock", .init(initialDNA: 1, initialPrimer: 2))

    private static func apChecks(_ name: String, _ stock: GlowingStagesModel.Configuration) -> Run {
        .init(name, configuration: stock, checking: [.TypeOK], deadlock: nil)
    }

    package static let scenarios = [upstream, upstreamSmallStock, aPstages, aPstagesSmallStock]
}
