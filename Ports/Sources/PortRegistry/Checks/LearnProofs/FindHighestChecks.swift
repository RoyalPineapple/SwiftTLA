import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum FindHighestChecks {
    package typealias Run = PortCheck<FindHighestModel.Machine>

    package static let mcFindHighest: Run = .init("MCFindHighest",
                    configuration: .init(maxLength: 3, maxNat: 4),
                    checking: [.TypeOK, .InductiveInvariant, .DoneIndexValue, .Correctness])

    package static let shortSequences: Run = .init("ShortSequences",
                    configuration: .init(maxLength: 2, maxNat: 3),
                    checking: [.TypeOK, .InductiveInvariant, .DoneIndexValue, .Correctness])

    package static let scenarios: [Run] = [mcFindHighest, shortSequences]
}
