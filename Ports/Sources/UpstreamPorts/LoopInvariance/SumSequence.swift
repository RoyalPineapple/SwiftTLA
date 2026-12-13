// A loop accumulates the sum of a sequence and relates the partial sum to the elements already
// visited.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/LoopInvariance/SumSequence.tla

import SwiftTLA
import SwiftTLAMacros

/// The upstream proof example's unbounded sequence-summing algorithm.
@TLAModel
package enum SumSequenceModel {
    package struct Configuration {
        @TLAName("Values") package let values: Set<Int>
    }

    package struct State {
        package var seq: [Int]
        package var sum: Int = 0
        package var n: Int = 1
    }

    package enum Action: String, CaseIterable, Sendable {
        case accumulate = "a"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SumSequence") { (model: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers)
            let state = State.initially(in: model, seq: .oneOf(Sequences(of: config.values)))
            Algorithm("SumSequence", fairness: .weak) {
                While(Action.accumulate, state.n <= state.seq.count) {
                    state.sum += state.seq[state.n]
                    state.n += 1
                }

                let sums = LetRec("SeqSum", over: Sequences(of: Int.all), taking: [Int].self,
                    { recursion, current in
                        If(current.isEmpty, then: 0,
                            else: current.head() + recursion(current.tail()))
                    }, in: { recursion in
                        Pair.literal(
                            recursion(state.seq.prefix(length: state.n - 1)),
                            recursion(state.seq.expr)
                        )
                    })
                let typeOK = Sequences(of: config.values).contains(state.seq)
                    && Int.all.contains(state.sum)
                    && state.n >= 1 && state.n <= state.seq.count + 1
                Invariant("TypeOK") {
                    typeOK
                }
                Invariant("Inv") {
                    typeOK
                    state.sum == sums.first()
                    !Finished() || state.n == state.seq.count + 1
                }
                Invariant("PCorrect") {
                    !Finished() || state.sum == sums.second()
                }
                Eventually("Termination", Finished())
            }
        }
    }
}
