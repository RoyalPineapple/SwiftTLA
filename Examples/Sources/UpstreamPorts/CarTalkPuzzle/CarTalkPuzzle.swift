// The puzzle asks which stone weights can measure every whole weight up to a given total.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/CarTalkPuzzle/CarTalkPuzzle.toolbox/Model_2/CarTalkPuzzle.tla

@_spi(AssumptionComparison) import SwiftTLA
import SwiftTLAMacros

@TLAName("CarTalkPuzzle") @TLAModel
package struct CarTalkPuzzleModel {
    @TLAName("N") package let totalWeight: Int
    @TLAName("P") package let pieceCount: Int
    package let findSolutions: Bool

    /// The printed solutions, after upstream's marker.
    struct SolutionsPrintout: Hashable {
        let marker: String
        let solutions: Set<[Int]>
    }

    /// The printed arithmetic check, after upstream's marker.
    struct ArithmeticPrintout: Hashable {
        let marker: String
        let weights: [Int]
    }

    static func isSorted(_ pieces: TotalMap<Int, Int>, _ pieceCount: Int) -> Bool {
        // Upstream's `(i+1)..P` is empty for the last piece; a closed Swift range there would trap.
        (1...pieceCount).allSatisfy { i in
            ((i + 1)..<(pieceCount + 1)).allSatisfy { j in pieces[i] <= pieces[j] }
        }
    }

    static func weighsEveryAmount(_ pieces: TotalMap<Int, Int>, _ totalWeight: Int, _ pieceCount: Int) -> Bool {
        let pans = Set.all(subsetsOf: 1...pieceCount)
        return (1...totalWeight).allSatisfy { weight in
            pans.contains { left in
                pans.contains { right in
                    left.intersection(right).isEmpty && weight + sum(pieces, over: left) == sum(pieces, over: right)
                }
            }
        }
    }

    static func allSolutions(_ totalWeight: Int, _ pieceCount: Int) -> Set<[Int]> {
        let indices = 1...pieceCount
        let breaks = TotalMap.all(from: indices, to: 1...totalWeight).filter { pieces in
            sum(pieces, over: Set(indices)) == totalWeight && isSorted(pieces, pieceCount)
        }
        return Set(breaks.filter { pieces in
            weighsEveryAmount(pieces, totalWeight, pieceCount)
        }.map { pieces in (1...pieceCount).map { index in pieces[index] } })
    }

    @Assumption var printedSolution: Bool {
        let marker = "$!@$!@$!@$!@$!"
        let threeToTheFourth = 3 * 3 * 3 * 3
        return findSolutions ? TLCComparison.record(SolutionsPrintout(marker: marker, solutions: Self.allSolutions(totalWeight, pieceCount)))
            : TLCComparison.record(ArithmeticPrintout(marker: marker, weights: [threeToTheFourth * 3 - 1, 40 + threeToTheFourth]))
    }
}
