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

    @TLAName("c") private(set) package var counters: [Int: Int]

    init(nodeCount: Int, counterModulus: Int) {
        self.nodeCount = nodeCount
        self.counterModulus = counterModulus
        counters = #anyOf(Dictionary.all(from: 0..<nodeCount, to: 0..<counterModulus))
    }

    @TLAName("CreateToken") @Action mutating func createToken() throws {
        try #when(counters[0]! == counters[nodeCount - 1]!)
        counters[0] = (counters[nodeCount - 1]! + 1) % counterModulus
    }

    @TLAName("PassToken") @Action mutating func passToken(@In(\Self.passers) i: Int) throws {
        try #when(counters[i]! != counters[i - 1]!)
        counters[i] = counters[i - 1]!
    }

    @Fairness var progress: FairnessRule<Action> { .weak(anyOf: [.createToken, .passToken]) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(counters.keys) == Set(nodes) && nodes.allSatisfy { node in (0..<counterModulus).contains(counters[node]!) }
    }

    /// Upstream `UniqueToken`: the counters read c, ..., c, c - 1, ..., c - 1 for some split, modulo M.
    var uniqueToken: Bool {
        (0...nodeCount).contains { split in
            (0..<split).allSatisfy { i in counters[i]! == counters[0]! }
                && (split..<nodeCount).allSatisfy { i in counters[i]! == (counters[0]! - 1 + counterModulus) % counterModulus }
        }
    }

    @TLAName("Stab") @Temporal var stabilizes: TemporalProperty { .eventuallyAlways(uniqueToken) }
}

package enum TokenRingChecks {
    package typealias Run = TokenRingModel.Machine.ValidationScenario

    package static let sixNodes: Run = .run("sixNodes",
                    configuration: .init(nodeCount: 6, counterModulus: 6),
                    checking: [.TypeOK, .Stab],
                    deadlock: nil)

    package static let apTokenRing: Run = .run("APTokenRing", configuration: .init(nodeCount: 6, counterModulus: 6), checking: [.TypeOK])

    package static let scenarios: [Run] = [sixNodes, apTokenRing]
}
