// The algorithm partitions a sequence and sorts its subranges.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/LoopInvariance/Quicksort.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum QuicksortModel {
    private enum Step: String, CaseIterable { case a }

    package static var spec: TLASpec {
        #spec("Quicksort") { model in
            Extends(.integers)
            let values = model.parameter(tlaName: "Values", as: Set<Int>.self,
                in: Subsets(of: Int.all))
            let maximumSequenceLength = model.parameter(tlaName: "MaxSeqLen", as: Int.self, in: Int.all)
            Assume(maximumSequenceLength >= 0)
            Algorithm("Quicksort", fairness: .weak) { scope in
                let seq = scope.sharedVar(initiallyIn: Sequences(
                    of: values, lengths: IntRange(1, through: maximumSequenceLength)))
                let seq0 = scope.sharedVar(initial: seq)
                let U = scope.sharedVar(initial:
                    Set<Set<Int>>([]).inserting(IntRange(1, through: seq.count)))

                While(Step.a, !U.isEmpty) {
                    With(U) { I in
                        If(I.count == 1) {
                            U.remove(I)
                        } else: {
                            Let(Select(from: I) { x in I.allSatisfy { y in x <= y } }) { minimum in
                                Let(Select(from: I) { x in I.allSatisfy { y in x >= y } }) { maximum in
                                    With(IntRange(minimum, through: maximum - 1)) { p in
                                        With(Sequences(of: values,
                                            lengths: IntRange(seq.count, through: seq.count)).filter { t in
                                            values.allSatisfy { value in
                                                IntRange(1, through: seq.count).filter { i in
                                                    t.expr[i] == value
                                                }.count == IntRange(1, through: seq.count).filter { i in
                                                    seq[i] == value
                                                }.count
                                            }
                                            && IntRange(1, through: seq.count).subtracting(I).allSatisfy { i in
                                                t.expr[i] == seq[i]
                                            }
                                            && I.allSatisfy { i in
                                                I.contains { j in t.expr[i] == seq[j] }
                                            }
                                            && I.allSatisfy { i in
                                                I.allSatisfy { j in
                                                    i > p || p >= j || t.expr[i] <= t.expr[j]
                                                }
                                            }
                                        }) { newseq in
                                            seq.set(newseq)
                                            U.set(U.removing(I)
                                                .inserting(IntRange(minimum, through: p))
                                                .inserting(IntRange(p + 1, through: maximum)))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                let typeOK = seq.count >= 1 && seq.count <= maximumSequenceLength
                    && seq0.count >= 1 && seq0.count <= maximumSequenceLength
                    && IntRange(1, through: seq.count).allSatisfy { i in values.contains(seq[i]) }
                    && IntRange(1, through: seq0.count).allSatisfy { i in values.contains(seq0[i]) }
                    && U.allSatisfy { I in
                        !I.isEmpty && I.isSubset(of: IntRange(1, through: seq0.count))
                    }
                let permutation = seq.count == seq0.count && IntRange(1, through: seq0.count).allSatisfy { original in
                    IntRange(1, through: seq.count).filter { i in seq[i] == seq0[original] }.count
                        == IntRange(1, through: seq0.count).filter { i in seq0[i] == seq0[original] }.count
                }
                let UV = U.union(IntRange(1, through: seq.count)
                    .subtracting(U.flatMapping { I in I.expr })
                    .mapping { i in Set<Int>([]).inserting(i) })
                Invariant("TypeOK") { typeOK }
                Invariant("PCorrect") {
                    !Finished() || (permutation && IntRange(1, through: seq.count).allSatisfy { p in
                        IntRange(p + 1, through: seq.count).allSatisfy { q in seq[p] <= seq[q] }
                    })
                }
                Invariant("Inv") {
                    typeOK
                    !Finished() || U.isEmpty
                    permutation
                    UV.flatMapping { I in I.expr } == IntRange(1, through: seq0.count)
                    UV.allSatisfy { I in
                        IntRange(1, through: seq0.count).contains { minimum in
                            IntRange(1, through: seq0.count).contains { maximum in
                                I == IntRange(minimum, through: maximum)
                            }
                        }
                        && UV.allSatisfy { J in
                            I == J || (I.intersection(J).isEmpty && I.allSatisfy { i in
                                J.allSatisfy { j in i >= j || seq[i] <= seq[j] }
                            })
                        }
                    }
                }
                Eventually("Termination", Finished())
            }
        }
    }
}

package enum QuicksortChecks {
    package typealias Run = QuicksortModel.Machine.ValidationScenario

    package static var mcQuicksort: Run {
        get throws {
            try .run("MCQuicksort",
                     configuration: .init(values: [1, 2, 3], maximumSequenceLength: 4),
                     checking: [.TypeOK, .PCorrect, .Inv, .Termination])
        }
    }

    package static var shortSequences: Run {
        get throws {
            try .run("ShortSequences",
                     configuration: .init(values: [0, 2], maximumSequenceLength: 3),
                     checking: [.TypeOK, .PCorrect, .Inv, .Termination])
        }
    }

    package static var scenarios: [Run] { get throws { try [mcQuicksort, shortSequences] } }
}
