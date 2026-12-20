import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ByzantineBroadcastChecks {
    package typealias Run = PortCheck<ByzantineBroadcastModel.Machine>

    package static let broadcast = broadcast("Broadcast", processCount: 4, threshold: 1, faultLimit: 1)
    package static let noBroadcast = noBroadcast("NoBroadcast", processCount: 10, threshold: 3, faultLimit: 2)
    package static let smallBroadcast = broadcast("SmallBroadcast", processCount: 3, threshold: 0, faultLimit: 0)
    package static let smallNoBroadcast = noBroadcast("SmallNoBroadcast", processCount: 4, threshold: 1, faultLimit: 1)

    private static func broadcast(_ name: String, processCount: Int, threshold: Int, faultLimit: Int) -> Run {
        .init(name, configuration: .init(processCount: processCount, threshold: threshold, faultLimit: faultLimit, noBroadcast: false),
             checking: [.TypeOK, .FCConstraints, .CorrLtl, .RelayLtl, .UnforgLtl])
    }

    private static func noBroadcast(_ name: String, processCount: Int, threshold: Int, faultLimit: Int) -> Run {
        .init(name, configuration: .init(processCount: processCount, threshold: threshold, faultLimit: faultLimit, noBroadcast: true),
             checking: [.TypeOK, .FCConstraints, .Unforg, .CorrLtl, .RelayLtl], behavior: .initialAndNext)
    }

    package static let scenarios = [broadcast, noBroadcast, smallBroadcast, smallNoBroadcast]
}
