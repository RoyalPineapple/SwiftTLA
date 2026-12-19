import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum DisruptorMPMCChecks {
    package typealias Run = PortCheck<DisruptorMPMCModel.Machine>

    package static let upstream = Run("Upstream",
        configuration: .init(writers: [.w1, .w2], readers: [.r1, .r2, .r3], bufferSize: 4, maxPublished: 10, emptySlot: .null),
        checking: [.NoDataRaces, .TypeOk],
        deadlock: nil)

    package static let livelinessCheck = Run("LivelinessCheck",
        configuration: .init(writers: [.w1, .w2], readers: [.r1, .r2], bufferSize: 4, maxPublished: 10, emptySlot: .null),
        checking: [.NoDataRaces, .TypeOk, .Liveliness],
        deadlock: nil)

    package static let smallSafety = Run("SmallSafety",
        configuration: .init(writers: [.r1], readers: [.w1], bufferSize: 2, maxPublished: 3, emptySlot: .null),
        checking: [.NoDataRaces, .TypeOk], deadlock: nil)

    package static let smallLiveness = Run("SmallLiveness",
        configuration: .init(writers: [.r1], readers: [.w1], bufferSize: 2, maxPublished: 3, emptySlot: .null),
        checking: [.NoDataRaces, .TypeOk, .Liveliness], deadlock: nil)
}
