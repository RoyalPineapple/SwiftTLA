import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum QuicksortChecks {
    package typealias Run = PortCheck<QuicksortModel.Machine>

    package static let mcQuicksort = run("MCQuicksort", .init(values: [1, 2, 3], maximumSequenceLength: 4))
    package static let shortSequences = run("ShortSequences", .init(values: [0, 2], maximumSequenceLength: 3))
    package static let scenarios = [mcQuicksort, shortSequences]

    private static func run(_ name: String, _ configuration: QuicksortModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.TypeOK, .PCorrect, .Inv, .Termination])
    }
}
