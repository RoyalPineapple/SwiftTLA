// Node zero creates a new token value and the other nodes copy their predecessor’s value.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd426/TokenRing.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct TokenRingModel {
    @TLAName("N") package let nodeCount: Int
    @TLAName("M") package let counterModulus: Int

    @Assumption var positiveNodeCount: Bool { nodeCount > 0 }
    @Assumption var positiveModulus: Bool { counterModulus > 0 }
    @Assumption var sufficientValues: Bool { nodeCount <= counterModulus + 1 }

    var nodes: Range<Int> { 0..<nodeCount }
    var passers: Range<Int> { 1..<nodeCount }

    @TLAName("c") private(set) package var counters: TotalMap<Int, Int>

    init(nodeCount: Int, counterModulus: Int) {
        self.nodeCount = nodeCount
        self.counterModulus = counterModulus
        counters = #anyOf(TotalMap.all(from: 0..<nodeCount, to: 0..<counterModulus))
    }

    @TLAName("CreateToken") @Action mutating func createToken() throws {
        try #when(counters[0] == counters[nodeCount - 1])
        counters[0] = (counters[0] + 1) % counterModulus
    }

    @TLAName("PassToken") @Action mutating func passToken(@In(\Self.passers) node: Int) throws {
        try #when(counters[node] != counters[node - 1])
        counters[node] = counters[node - 1]
    }

    @Fairness var progress: FairnessRule<Action> { .weak(anyOf: [.createToken, .passToken]) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(counters.keys) == Set(nodes) && counters.values.allSatisfy { (0..<counterModulus).contains($0) }
    }

    // A single boundary separates the current value from its predecessor.
    var uniqueToken: Bool {
        let current = counters[0]
        let previous = current == 0 ? counterModulus - 1 : current - 1
        return (0...nodeCount).contains { split in
            (0..<split).allSatisfy { counters[$0] == current }
                && (split..<nodeCount).allSatisfy { counters[$0] == previous }
        }
    }

    @TLAName("Stab") @Temporal var stabilizes: TemporalProperty { .eventuallyAlways(uniqueToken) }
}
