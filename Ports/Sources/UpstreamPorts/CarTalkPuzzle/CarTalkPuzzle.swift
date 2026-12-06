// The puzzle asks which stone weights can measure every whole weight up to a given total.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/CarTalkPuzzle/CarTalkPuzzle.toolbox/Model_2/CarTalkPuzzle.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum CarTalkPuzzleModel {
    package static var spec: TLASpec {
        #spec("CarTalkPuzzle") { scope in
            Extends(.integers, .sequences, .finiteSets, .tlc)
            Import(FunctionsModule.module)
            let N = scope.parameter(as: Int.self, in: Int.all)
            let P = scope.parameter(as: Int.self, in: Int.all)
            let findSolutions = scope.parameter(as: Bool.self)
            let indices = IntRange(1, through: P)
            let weights = IntRange(1, through: N)
            let marker = "$!@$!@$!@$!@$!"
            let breaks = Functions(from: indices, to: weights).filter { pieces in
                Sum(pieces, over: indices) == N && indices.allSatisfy { i in
                    IntRange(i.expr + 1, through: P).allSatisfy { j in pieces[i.expr] <= pieces[j.expr] }
                }
            }
            let pans = Subsets(of: indices)
            let solutions = breaks.filter { pieces in
                weights.allSatisfy { weight in
                    pans.contains { left in
                        pans.contains { right in
                            left.intersection(right).isEmpty
                                && weight.expr + Sum(pieces, over: left) == Sum(pieces, over: right)
                        }
                    }
                }
            }.mapping { pieces in SequenceMapping(length: P) { i in pieces[i.expr] } }
            let threeToTheFourth = 3 * 3 * 3 * 3
            Assume(If(findSolutions, then: PrintT(Pair.literal(marker, solutions)),
                else: PrintT(Pair.literal(marker, Pair<Int, Int>.literal(threeToTheFourth * 3 - 1, 40 + threeToTheFourth)))))
        }
    }
}

package enum CarTalkPuzzleChecks {
    package typealias Run = CarTalkPuzzleModel.ValidationScenario

    package static var arithmetic: Run { get throws { try .init(name: "Arithmetic", configuration: .init(N: 40, P: 4, findSolutions: false)) } }

    package static var allSolutions: Run { get throws { try .init(name: "AllSolutions", configuration: .init(N: 15, P: 4, findSolutions: true)) } }

    package static var fivePieceSolutions: Run { get throws { try .init(name: "FivePieceSolutions", configuration: .init(N: 121, P: 5, findSolutions: true)) } }
}
