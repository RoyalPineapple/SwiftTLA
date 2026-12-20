import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ConsensusChecks {
    package typealias Run = PortCheck<ConsensusModel.Machine>

    package static var published: Run {
        .init("published",
             label: "Consensus",
             configuration: .init(choices: [.one, .two, .three]),
             checking: [.TypeOK, .Inv, .Success],
             deadlock: nil)
    }

    package static var twoChoices: Run {
        .init("TwoChoices",
             configuration: .init(choices: [.one, .three]),
             checking: [.TypeOK, .Inv, .Success],
             deadlock: nil)
    }

    package static var scenarios: [Run] { [published, twoChoices] }
}
