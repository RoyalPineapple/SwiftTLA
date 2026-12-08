// The puzzle asks which stone weights can measure every whole weight up to a given total.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/CarTalkPuzzle/CarTalkPuzzle.toolbox/Model_2/CarTalkPuzzle.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum CarTalkPuzzleModel {
    package struct Configuration {
        @TLAName("N") package let totalWeight: Int
        @TLAName("P") package let pieceCount: Int
        package let findSolutions: Bool
    }

    package static var spec: TLASpec {
        #spec(configuration: Configuration.self, named: "CarTalkPuzzle") { config in
            Extends(.integers, .sequences, .finiteSets, .tlc)
            Import(FunctionsModule.module)
            let indices = IntRange(1, through: config.pieceCount)
            let weights = IntRange(1, through: config.totalWeight)
            let marker = "$!@$!@$!@$!@$!"
            let breaks = Functions(from: indices, to: weights).filter { pieces in
                Sum(pieces, over: indices) == config.totalWeight && indices.allSatisfy { i in
                    IntRange(i.expr + 1, through: config.pieceCount).allSatisfy { j in pieces[i.expr] <= pieces[j.expr] }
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
            }.mapping { pieces in SequenceMapping(length: config.pieceCount) { i in pieces[i.expr] } }
            let threeToTheFourth = 3 * 3 * 3 * 3
            Assume(If(config.findSolutions, then: PrintT(Pair.literal(marker, solutions)),
                else: PrintT(Pair.literal(marker, Pair<Int, Int>.literal(threeToTheFourth * 3 - 1, 40 + threeToTheFourth)))))
        }
    }
}

package enum CarTalkPuzzleChecks {
    package typealias Run = CarTalkPuzzleModel.ValidationScenario

    package static let arithmetic: Run = .init(name: "Arithmetic", configuration: .init(totalWeight: 40, pieceCount: 4, findSolutions: false))

    package static let allSolutions: Run = .init(name: "AllSolutions", configuration: .init(totalWeight: 15, pieceCount: 4, findSolutions: true))

    package static let fivePieceSolutions: Run = .init(name: "FivePieceSolutions", configuration: .init(totalWeight: 121, pieceCount: 5, findSolutions: true))
}
