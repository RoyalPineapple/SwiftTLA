import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum GlowingProductChecks {
    package typealias Run = PortCheck<GlowingProductModel.Machine>

    package static let upstream = publishedChecks("Upstream", .init(initialDNA: 5, initialPrimer: 5))
    package static let upstreamSmallStock = publishedChecks("UpstreamSmallStock", .init(initialDNA: 1, initialPrimer: 2))

    private static func publishedChecks(_ name: String, _ stock: GlowingProductModel.Configuration) -> Run {
        .init(name, configuration: stock, checking: [.TypeOK, .thirdCycleProduct, .primerDepleted, .stagesSpec], deadlock: nil)
    }

    package static let scenarios = [upstream, upstreamSmallStock]
}
