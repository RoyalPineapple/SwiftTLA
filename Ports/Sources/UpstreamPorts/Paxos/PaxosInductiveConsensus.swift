// This inductive check starts from any permitted consensus state with at most one chosen value.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Paxos/MCConsensus.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("MCConsensus") @TLAModel
package struct PaxosInductiveConsensusModel {
    @TLAName("Value") package let values: Set<String>
    private(set) package var chosen: Set<String>

    init(values: Set<String>) {
        self.values = values
        chosen = #anyOf(Set.all(subsetsOf: values).filter { subset in subset.count <= 1 })
    }

    @Assumption var nonemptyValues: Bool { !values.isEmpty }

    @TLAName("Next") @Action mutating func choose() throws {
        try #when(chosen.isEmpty)
        let value = try #oneOf(values)
        chosen.insert(value)
    }

    @TLAName("Inv") @Invariant var invariant: Bool { chosen.isSubset(of: values) && chosen.count <= 1 }
}

package enum PaxosInductiveConsensusChecks {
    package typealias Run = PaxosInductiveConsensusModel.Machine.ValidationScenario

    package static let published = Run.run("published", configuration: .init(values: ["a", "b", "c"]),
                                           checking: [.Inv], deadlock: nil)
    package static let newValues = Run.run("NewValues", configuration: .init(values: ["red", "green", "blue", "orange"]),
                                           checking: [.Inv], deadlock: nil)
}
