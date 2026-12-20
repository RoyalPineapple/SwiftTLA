import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum DisruptorSPMCChecks {
    package typealias Run = PortCheck<DisruptorSPMCModel.Machine>

    package static let upstream = Run("Upstream",
        configuration: .init(writers: [.w], readers: [.r1, .r2, .r3], bufferSize: 4, maxPublished: 10, emptySlot: .null),
        checking: [.NoDataRaces, .TypeOk, .Liveliness],
        deadlock: nil)

    package static let small = Run("Small",
        configuration: .init(writers: [.r1], readers: [.w], bufferSize: 2, maxPublished: 3, emptySlot: .null),
        checking: [.NoDataRaces, .TypeOk, .Liveliness], deadlock: nil)
}
