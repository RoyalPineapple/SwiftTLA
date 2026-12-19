// The model evaluates the stone-weighing puzzle with the configured weights.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Stones/Stones.tla

import SwiftTLA
import SwiftTLAMacros

/// The published stone-scale puzzle, evaluated as a configured assumption.
@TLAName("Stones") @TLAModel
package struct StonesModel {
    @TLAName("W") package let totalWeight: Int
    @TLAName("N") package let stoneCount: Int

    @TLAName("SeqSum")
    static func sum(_ sequence: [Int]) -> Int {
        sequence.isEmpty ? 0 : sequence[0] + sum(Array(sequence.dropFirst()))
    }

    /// Stone weights chosen so far, heaviest last, and the weight still to share out.
    struct PartialPartition: Hashable {
        let weights: [Int]
        let remaining: Int
    }

    static func partitions(_ totalWeight: Int, _ stoneCount: Int) -> Set<[Int]> {
        func extend(_ input: PartialPartition) -> Set<[Int]> {
            guard input.weights.count < stoneCount else { return Set([input.weights]) }
            let maximum = input.weights.isEmpty ? input.remaining : input.weights[0]
            let candidates = (1...maximum).filter { weight in
                stoneCount - input.weights.count - 1 <= input.remaining - weight
                    && input.remaining <= weight * (stoneCount - input.weights.count)
            }
            return Set(candidates.flatMap { weight in
                extend(PartialPartition(weights: [weight] + input.weights, remaining: input.remaining - weight))
            })
        }
        return extend(PartialPartition(weights: [Int](), remaining: totalWeight))
    }

    static func weighsEveryAmount(_ partition: [Int], _ totalWeight: Int, _ stoneCount: Int) -> Bool {
        let choices = TotalMap.all(from: 1...stoneCount, to: -1...1)
        return (1...totalWeight).allSatisfy { weight in
            choices.contains { coefficients in
                sum((1...stoneCount).map { index in coefficients[index] * partition[index - 1] }) == weight
            }
        }
    }

    @Assumption var printedSolution: Bool {
        totalWeight >= 0 && stoneCount >= 1 && stoneCount <= totalWeight
            && (Self.partitions(totalWeight, stoneCount).contains { partition in
                Self.weighsEveryAmount(partition, totalWeight, stoneCount) ? printValue(partition) : false
            } || printValue("No solution"))
    }
}

package enum StonesChecks {
    package typealias Run = StonesModel.ValidationScenario

    package static let published: Run = .init(name: "Stones", configuration: .init(totalWeight: 40, stoneCount: 4))
    package static let small: Run = .init(name: "Small", configuration: .init(totalWeight: 4, stoneCount: 2))
}
