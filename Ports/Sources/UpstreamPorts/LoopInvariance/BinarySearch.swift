// Binary search narrows an interval in a sorted sequence until it finds the target or exhausts
// the interval.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/LoopInvariance/BinarySearch.tla

import SwiftTLA
import SwiftTLAMacros

/// The published bounded PlusCal binary-search model.
///
/// The input is an assumption: `seq` is selected from the finite set of
/// nondecreasing sequences. The `While` body is the source's one labeled
/// atomic step, including its two scoped `with` bindings.
@TLAModel
package enum BinarySearchModel {
    package struct State {
        @TLAName("seq") package var sortedValues: [Int]
        @TLAName("val") package var searchValue: Int
        package var low: Int = 1
        package var high: Int
        package var result: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case probeMidpointOrFinish = "a"
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "BinarySearch") { (model: SpecificationScope) in
            Extends(.integers)
            let values = model.parameter(tlaName: "Values", as: Set<Int>.self,
                in: Subsets(of: Int.all))
            let maximumSequenceLength = model.parameter(tlaName: "MaxSeqLen", as: Int.self, in: Int.all)
            Assume(maximumSequenceLength >= 0)
            let state = State.initially(in: model,
                sortedValues: .oneOf(SortedSequences(
                    of: values,
                    lengths: IntRange(1, through: maximumSequenceLength)
                )),
                searchValue: .oneOf(values),
                high: .value(State.initial(\.sortedValues).count))
            Algorithm("BinarySearch", fairness: .weak) {


                While(Action.probeMidpointOrFinish, state.low <= state.high && state.result == 0) {
                    Let((state.low + state.high).integerDivided(by: 2)) { mid in
                        Let(state.sortedValues[mid.expr]) { middleValue in
                            If(middleValue == state.searchValue) {
                                state.result.set(mid.expr)
                            }.ElseIf(state.searchValue < middleValue) {
                                state.high.set(mid.expr - 1)
                            } else: {
                                state.low.set(mid.expr + 1)
                            }
                        }
                    }
                }

                let typeOK = state.sortedValues.count >= 1 && state.sortedValues.count <= maximumSequenceLength
                    && IntRange(1, through: state.sortedValues.count).allSatisfy { index in
                        values.contains(state.sortedValues[index])
                            && IntRange(index + 1, through: state.sortedValues.count).allSatisfy { other in
                                state.sortedValues[index] <= state.sortedValues[other]
                            }
                    }
                    && values.contains(state.searchValue)
                    && state.low >= 1 && state.low <= state.sortedValues.count + 1
                    && state.high >= 0 && state.high <= state.sortedValues.count
                    && state.result >= 0 && state.result <= state.sortedValues.count
                Invariant("TypeOK") { typeOK }
                let containsValue = state.sortedValues.contains(state.searchValue)
                Invariant("Inv") {
                    typeOK
                    state.result == 0 || (state.sortedValues.count > 0 && state.sortedValues[state.result] == state.searchValue)
                    Finished() || If(
                        containsValue,
                        then: IntRange(state.low, through: state.high).contains { index in state.sortedValues[index] == state.searchValue },
                        else: state.result == 0
                    )
                    !Finished() || state.result != 0
                        || !containsValue
                }
                Invariant("resultCorrect") {
                    (!Finished()) || If(
                        containsValue,
                        then: state.sortedValues[state.result] == state.searchValue,
                        else: state.result == 0
                    )
                }
                Eventually("Termination", Finished())
            }
        }
    }
}

package enum BinarySearchChecks {
    package typealias Run = BinarySearchModel.Machine.ValidationScenario

    package static var mcBinarySearch: Run {
        get throws {
            try .run("MCBinarySearch",
                     configuration: .init(values: [1, 2, 3, 4, 5], maximumSequenceLength: 8),
                     checking: [.TypeOK, .Inv, .resultCorrect, .Termination])
        }
    }

    package static var shortSequences: Run {
        get throws {
            try .run("ShortSequences",
                     configuration: .init(values: [0, 2, 5], maximumSequenceLength: 3),
                     checking: [.TypeOK, .Inv, .resultCorrect, .Termination])
        }
    }

    package static var scenarios: [Run] { get throws { try [mcBinarySearch, shortSequences] } }
}
