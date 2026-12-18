// The consensus specification records the value chosen by the protocol.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/PaxosHowToWinATuringAward/Consensus.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct TuringConsensusModel {
    package enum Choice: CaseIterable {
        case a, b, c, v1, v2
    }

    @TLAName("Value") package let choices: Set<Choice>

    private(set) package var chosen: Set<Choice> = []

    @TLAName("Next") @Action mutating func choose() throws {
        try require(chosen.isEmpty)
        let value = try oneOf(choices)
        chosen.insert(value)
    }

    @TLAName("Inv") @Invariant var inv: Bool {
        chosen.isSubset(of: choices) && chosen.count <= 1
    }
}

package enum TuringConsensusChecks {
    package typealias Run = TuringConsensusModel.Machine.ValidationScenario

    package static var published: Run {
        .run("published",
             configuration: .init(choices: [.a, .b, .c]),
             checking: [.Inv],
             deadlock: nil)
    }

    package static var twoChoices: Run {
        .run("TwoChoices",
             configuration: .init(choices: [.a, .c]),
             checking: [.Inv],
             deadlock: nil)
    }

    package static var scenarios: [Run] { [published, twoChoices] }
}
