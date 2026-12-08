// The model evaluates the stone-weighing puzzle with the configured weights.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Stones/Stones.tla

import SwiftTLA
import SwiftTLAMacros

/// The published stone-scale puzzle, evaluated as a configured assumption.
@TLAModel
package enum StonesModel {
    package struct Configuration {
        @TLAName("W") package let totalWeight: Int
        @TLAName("N") package let stoneCount: Int
    }

    package static var spec: TLASpec {
        #spec(configuration: Configuration.self, named: "Stones") { config in
            Extends(.integers, .sequences, .finiteSets, .tlc)
            Assume(config.totalWeight >= 0 && config.stoneCount >= 1 && config.stoneCount <= config.totalWeight &&
                LetRec("SeqSum", taking: [Int].self,
                    { (seqSum: LocalRecursion<[Int], Int>, sequence: WithValue<[Int]>) in
                        If(sequence.isEmpty, then: 0,
                            else: sequence.head() + seqSum(sequence.tail()))
                    }, in: { seqSum in
                        LetRec("Partitions", taking: Pair<[Int], Int>.self,
                            { (partitions: LocalRecursion<Pair<[Int], Int>, SetExpr<[Int]>>,
                               input: WithValue<Pair<[Int], Int>>) in
                                If(input.first().count == config.stoneCount,
                                   then: SetExpr<[Int]>.literal(input.first()),
                                   else: IntRange(1, through: If(input.first().isEmpty,
                                       then: input.second(), else: input.first().head()))
                                       .filter { x in
                                           config.stoneCount - input.first().count - 1 <= input.second() - x.expr
                                               && input.second() <= x.expr * (config.stoneCount - input.first().count)
                                       }
                                       .flatMapping { x in
                                           partitions(Pair.literal(
                                               input.first().prepending(x.expr),
                                               input.second() - x.expr))
                                       })
                            }, in: { partitions in
                                partitions(Pair.literal(Array<Int>(), config.totalWeight)).contains { partition in
                                    If(IntRange(1, through: config.totalWeight).allSatisfy { weight in
                                        Functions(from: IntRange(1, through: config.stoneCount),
                                                             to: IntRange(-1, through: 1)).contains { coefficients in
                                            seqSum(SequenceMapping(length: config.stoneCount) { index in
                                                coefficients[index.expr] * partition[index.expr]
                                            }) == weight.expr
                                        }
                                    }, then: PrintT(partition), else: false)
                                } || PrintT("No solution")
                            })
                    }))
        }
    }
}

package enum StonesChecks {
    package typealias Run = StonesModel.ValidationScenario

    package static let published: Run = .init(name: "Stones", configuration: .init(totalWeight: 40, stoneCount: 4))
    package static let small: Run = .init(name: "Small", configuration: .init(totalWeight: 4, stoneCount: 2))
}
