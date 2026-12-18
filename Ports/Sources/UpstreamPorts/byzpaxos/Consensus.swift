// A single step chooses one proposed value and later steps cannot choose a different one.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/byzpaxos/Consensus.tla

import SwiftTLA
import SwiftTLAMacros

/// The single translated consensus step and its safety and liveness checks.
@TLAName("Consensus") @TLAModel
package struct ConsensusModel {
    package enum Choice: CaseIterable {
        @TLAName("v1") case one
        @TLAName("v2") case two
        @TLAName("v3") case three
    }

    @TLAName("Value") package let choices: Set<Choice>
    private(set) package var chosen: Set<Choice> = Set<Choice>()

    @Assumption var nonemptyValues: Bool { !choices.isEmpty }

    // The published translation has one repeating label and no program counter.
    @Fair @TLAName("Next") @Action mutating func choose() throws {
        try #when(chosen.isEmpty)
        let value = try #oneOf(choices)
        chosen.insert(value)
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { chosen.isSubset(of: choices) }
    @TLAName("Inv") @Invariant var invariant: Bool { chosen.isSubset(of: choices) && chosen.count <= 1 }
    @TLAName("Success") @Temporal var success: TemporalProperty { .eventually(!chosen.isEmpty) }
}

package enum ConsensusChecks {
    package typealias Run = ConsensusModel.Machine.ValidationScenario

    package static var published: Run {
        .run("published",
             label: "Consensus",
             configuration: .init(choices: [.one, .two, .three]),
             checking: [.TypeOK, .Inv, .Success],
             deadlock: nil)
    }

    package static var twoChoices: Run {
        .run("TwoChoices",
             configuration: .init(choices: [.one, .three]),
             checking: [.TypeOK, .Inv, .Success],
             deadlock: nil)
    }

    package static var scenarios: [Run] { [published, twoChoices] }
}
