// The model evaluates the stone-weighing puzzle with the configured weights.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Stones/Stones.tla

import SwiftTLA
import SwiftTLAMacros

/// The published stone-scale puzzle, evaluated as a configured assumption.
@TLAModel
package enum StonesModel {
    package static var spec: TLASpec {
        #spec("Stones") { scope in
            Extends(.integers, .sequences, .finiteSets, .tlc)
            let W = scope.parameter(as: Int.self, in: Int.all)
            let N = scope.parameter(as: Int.self, in: Int.all)
            Assume(W >= 0 && N >= 1 && N <= W &&
                LetRec("SeqSum", taking: [Int].self,
                    { (seqSum: LocalRecursion<[Int], Int>, sequence: WithValue<[Int]>) in
                        If(sequence.isEmpty, then: 0,
                            else: sequence.head() + seqSum(sequence.tail()))
                    }, in: { seqSum in
                        LetRec("Partitions", taking: Pair<[Int], Int>.self,
                            { (partitions: LocalRecursion<Pair<[Int], Int>, SetExpr<[Int]>>,
                               input: WithValue<Pair<[Int], Int>>) in
                                If(input.first().count == N,
                                   then: SetExpr<[Int]>.literal(input.first()),
                                   else: IntRange(1, through: If(input.first().isEmpty,
                                       then: input.second(), else: input.first().head()))
                                       .filter { x in
                                           N - input.first().count - 1 <= input.second() - x.expr
                                               && input.second() <= x.expr * (N - input.first().count)
                                       }
                                       .flatMapping { x in
                                           partitions(Pair.literal(
                                               input.first().prepending(x.expr),
                                               input.second() - x.expr))
                                       })
                            }, in: { partitions in
                                partitions(Pair.literal(Array<Int>(), W)).contains { partition in
                                    If(IntRange(1, through: W).allSatisfy { weight in
                                        Functions(from: IntRange(1, through: N),
                                                             to: IntRange(-1, through: 1)).contains { coefficients in
                                            seqSum(SequenceMapping(length: N) { index in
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

    package static var published: Run { get throws { try .init(name: "Stones", configuration: .init(W: 40, N: 4)) } }
}
