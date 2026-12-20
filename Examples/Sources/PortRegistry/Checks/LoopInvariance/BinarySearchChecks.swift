import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum BinarySearchChecks {
    package typealias Run = PortCheck<BinarySearchModel.Machine>

    package static let mcBinarySearch = run("MCBinarySearch", .init(values: [1, 2, 3, 4, 5], maximumSequenceLength: 8))
    package static let shortSequences = run("ShortSequences", .init(values: [0, 2, 5], maximumSequenceLength: 3))
    package static let scenarios = [mcBinarySearch, shortSequences]

    private static func run(_ name: String, _ configuration: BinarySearchModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.TypeOK, .Inv, .resultCorrect, .Termination])
    }
}
