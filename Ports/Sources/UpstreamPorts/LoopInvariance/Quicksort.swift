// The algorithm partitions a sequence and sorts its subranges.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/LoopInvariance/Quicksort.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum QuicksortModel {
    package struct State {
        @TLAName("seq") package var sequence: [Int]
        @TLAName("seq0") package var originalSequence: [Int]
        @TLAName("U") package var pendingRanges: Set<Set<Int>>
    }

    package enum Action: String, CaseIterable, Sendable {
        case partitionOrRemoveSingleton = "a"
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Quicksort") { (model: SpecificationScope) in
            Extends(.integers)
            let values = model.parameter(tlaName: "Values", as: Set<Int>.self,
                in: Subsets(of: Int.all))
            let maximumSequenceLength = model.parameter(tlaName: "MaxSeqLen", as: Int.self, in: Int.all)
            Assume(maximumSequenceLength >= 0)
            let state = State.initially(in: model,
                sequence: .oneOf(Sequences(
                    of: values, lengths: IntRange(1, through: maximumSequenceLength))),
                originalSequence: .value(State.initial(\.sequence)),
                pendingRanges: .value(Set<Set<Int>>([]).inserting(IntRange(1, through: State.initial(\.sequence).count))))
            Algorithm("Quicksort", fairness: .weak) {
                While(Action.partitionOrRemoveSingleton, !state.pendingRanges.isEmpty) {
                    With(state.pendingRanges) { I in
                        If(I.count == 1) {
                            state.pendingRanges.remove(I)
                        } else: {
                            Let(Select(from: I) { x in I.allSatisfy { y in x <= y } }) { minimum in
                                Let(Select(from: I) { x in I.allSatisfy { y in x >= y } }) { maximum in
                                    With(IntRange(minimum, through: maximum - 1)) { p in
                                        With(Sequences(of: values,
                                            lengths: IntRange(state.sequence.count, through: state.sequence.count)).filter { t in
                                            values.allSatisfy { value in
                                                IntRange(1, through: state.sequence.count).filter { i in
                                                    t.expr[i] == value
                                                }.count == IntRange(1, through: state.sequence.count).filter { i in
                                                    state.sequence[i] == value
                                                }.count
                                            }
                                            && IntRange(1, through: state.sequence.count).subtracting(I).allSatisfy { i in
                                                t.expr[i] == state.sequence[i]
                                            }
                                            && I.allSatisfy { i in
                                                I.contains { j in t.expr[i] == state.sequence[j] }
                                            }
                                            && I.allSatisfy { i in
                                                I.allSatisfy { j in
                                                    i > p || p >= j || t.expr[i] <= t.expr[j]
                                                }
                                            }
                                        }) { newseq in
                                            state.sequence.set(newseq)
                                            state.pendingRanges.set(state.pendingRanges.removing(I)
                                                .inserting(IntRange(minimum, through: p))
                                                .inserting(IntRange(p + 1, through: maximum)))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                let typeOK = state.sequence.count >= 1 && state.sequence.count <= maximumSequenceLength
                    && state.originalSequence.count >= 1 && state.originalSequence.count <= maximumSequenceLength
                    && IntRange(1, through: state.sequence.count).allSatisfy { i in values.contains(state.sequence[i]) }
                    && IntRange(1, through: state.originalSequence.count).allSatisfy { i in values.contains(state.originalSequence[i]) }
                    && state.pendingRanges.allSatisfy { I in
                        !I.isEmpty && I.isSubset(of: IntRange(1, through: state.originalSequence.count))
                    }
                let permutation = state.sequence.count == state.originalSequence.count && IntRange(1, through: state.originalSequence.count).allSatisfy { original in
                    IntRange(1, through: state.sequence.count).filter { i in state.sequence[i] == state.originalSequence[original] }.count
                        == IntRange(1, through: state.originalSequence.count).filter { i in state.originalSequence[i] == state.originalSequence[original] }.count
                }
                let UV = state.pendingRanges.union(IntRange(1, through: state.sequence.count)
                    .subtracting(state.pendingRanges.flatMapping { I in I.expr })
                    .mapping { i in Set<Int>([]).inserting(i) })
                Invariant("TypeOK") { typeOK }
                Invariant("PCorrect") {
                    !Finished() || (permutation && IntRange(1, through: state.sequence.count).allSatisfy { p in
                        IntRange(p + 1, through: state.sequence.count).allSatisfy { q in state.sequence[p] <= state.sequence[q] }
                    })
                }
                Invariant("Inv") {
                    typeOK
                    !Finished() || state.pendingRanges.isEmpty
                    permutation
                    UV.flatMapping { I in I.expr } == IntRange(1, through: state.originalSequence.count)
                    UV.allSatisfy { I in
                        IntRange(1, through: state.originalSequence.count).contains { minimum in
                            IntRange(1, through: state.originalSequence.count).contains { maximum in
                                I == IntRange(minimum, through: maximum)
                            }
                        }
                        && UV.allSatisfy { J in
                            I == J || (I.intersection(J).isEmpty && I.allSatisfy { i in
                                J.allSatisfy { j in i >= j || state.sequence[i] <= state.sequence[j] }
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
