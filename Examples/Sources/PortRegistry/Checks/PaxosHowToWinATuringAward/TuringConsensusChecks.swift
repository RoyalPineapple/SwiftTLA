import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TuringConsensusChecks {
    package typealias Run = PortCheck<TuringConsensusModel.Machine>

    package static var published: Run {
        .init("published",
             configuration: .init(choices: [.a, .b, .c]),
             checking: [.Inv],
             deadlock: nil)
    }

    package static var twoChoices: Run {
        .init("TwoChoices",
             configuration: .init(choices: [.a, .c]),
             checking: [.Inv],
             deadlock: nil)
    }

    package static var scenarios: [Run] { [published, twoChoices] }
}
