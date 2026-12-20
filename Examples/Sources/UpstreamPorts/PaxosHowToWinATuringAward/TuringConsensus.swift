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
        try #when(chosen.isEmpty)
        let value = try #oneOf(choices)
        chosen.insert(value)
    }

    @TLAName("Inv") @Invariant var inv: Bool {
        chosen.isSubset(of: choices) && chosen.count <= 1
    }
}
